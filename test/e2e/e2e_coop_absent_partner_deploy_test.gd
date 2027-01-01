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
const AmbushFacade := preload("res://test/support/coop_ambush_facade.gd")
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


func _wait_deploy_phase(main: Node, want: String, max_ms: int = 3000) -> void:
	var deadline := Time.get_ticks_msec() + max_ms
	while str(Facade.deploy_fsm(main).get("phase", "")) != want and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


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


func _wait_node_near(node: Node3D, target_world: Vector3, max_ms := 1500) -> void:
	var deadline := Time.get_ticks_msec() + max_ms
	while Time.get_ticks_msec() < deadline:
		if Vector2(node.global_position.x - target_world.x, node.global_position.z - target_world.z).length() < 0.04:
			return
		await get_tree().process_frame


func _drag_model_to(room: Dictionary, acting: Node, node: Node3D, target_world: Vector3) -> bool:
	var mid := (node.global_position + target_world) * 0.5
	var pivot: Node = acting.get_node_or_null("CameraPivot")
	if pivot != null:
		pivot.set_process(false)
	var cam := Facade.focus_table_for_input(acting, room["mains"], mid)
	await E2EBoot.settle(get_tree(), 2)
	cam = Facade.focus_table_for_input(acting, room["mains"], mid)
	var vp := acting.get_viewport()
	var p0 := cam.unproject_position(node.global_position + Vector3(0.0, 0.04, 0.0))
	var p1 := cam.unproject_position(target_world)
	E2EBoot.click_canvas(vp, p0, true)
	await E2EBoot.settle(get_tree(), 2)
	if not Facade.is_dragging(acting):
		E2EBoot.click_canvas(vp, p0, false)
		await E2EBoot.settle(get_tree(), 2)
		if pivot != null:
			pivot.set_process(true)
		return false
	E2EBoot.motion_canvas(vp, p1, p1 - p0, MOUSE_BUTTON_MASK_LEFT)
	await _wait_node_near(node, target_world)
	await E2EBoot.settle(get_tree(), 2)
	E2EBoot.click_canvas(vp, p1, false)
	await E2EBoot.settle(get_tree(), 3)
	if pivot != null:
		pivot.set_process(true)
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
	var sync_deadline := Time.get_ticks_msec() + 5000
	var g_rejoined_unit: GameUnit = null
	while Time.get_ticks_msec() < sync_deadline:
		g_rejoined_unit = gmain.opr_army_manager.get_game_unit_by_id("u_partner")
		if g_rejoined_unit != null and not g_rejoined_unit.models.is_empty() and g_rejoined_unit.models[0].node != null and not gmain.save_manager.is_restore_in_flight():
			break
		await get_tree().process_frame
	await E2EBoot.settle(get_tree(), 4)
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
	await _wait_node_near(h_node, partner_drop)
	await E2EBoot.settle(get_tree(), 4)
	var gcam := gmain.get_viewport().get_camera_3d()
	assert_float(Vector2(h_node.global_position.x - partner_drop.x, h_node.global_position.z - partner_drop.z).length()).override_failure_message(
		"h=%s g=%s cam=%s rot=%s" % [str(h_node.global_position), str(g_rejoined_node.global_position), str(gcam.global_position if gcam else Vector3.ZERO), str(gcam.global_rotation_degrees if gcam else Vector3.ZERO)]).is_less(0.05)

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


func test_partial_ambush_squad_returns_to_tray_when_partner_is_gone_and_done_finishes() -> void:
	var room := await _boot_room(true, true)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var m0_tray := Vector3(0.35, 0.0, 0.90)
	var m1_tray := Vector3(0.45, 0.0, 0.90)
	var drop_spot := Vector3(0.35, 0.0, 0.45)
	_mirror_unit(room, 1, "u_host", "HostGuard", Vector3(-0.20, 0.0, 0.45))
	_mirror_unit(room, 2, "u_partner_ord", "PartnerGuard", Vector3(0.05, 0.0, 0.45))
	var u_ambush := _mirror_unit(room, 2, "u_partner_ambush", "PartnerAmbush", m0_tray, ["Ambush"], [m1_tray])
	_mirror_unit(room, 3, "u_ai", "NachtOne", Vector3(0.0, 0.0, -0.90))

	await Facade.deploy_begin_side(hmain, "neg_z", false)
	Facade.set_human_deploy(hmain)
	Facade.clear_log(hmain)
	assert_bool(SoloController.unit_in_reserve(u_ambush["h"])).is_true()

	# Guest drags ONE of the TWO Ambush models onto the table inside the zone and commits the drop.
	var g_m0: Node3D = u_ambush["g"].models[0].node
	var h_m0: Node3D = u_ambush["h"].models[0].node
	var h_m1: Node3D = u_ambush["h"].models[1].node
	var w_m0: Node3D = u_ambush["w"].models[0].node
	assert_bool(await _drag_model_to(room, gmain, g_m0, drop_spot)).override_failure_message(
		"guest must be able to drag one model of their Ambush squad onto the table").is_true()
	await _wait_node_near(h_m0, drop_spot)
	await E2EBoot.settle(get_tree(), 4)
	assert_float(Vector2(h_m0.global_position.x - drop_spot.x, h_m0.global_position.z - drop_spot.z).length()).override_failure_message(
		"fixture: host must see the guest's committed single-model drop on the table").is_less(0.05)
	assert_vector(h_m1.global_position).is_equal_approx(m1_tray, Vector3(0.01, 0.01, 0.01))

	# Guest disconnects before placing the second model; while grace runs, model 0 stays on the table.
	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 0.50)
	assert_bool(hnet.seats_away.has(2)).is_true()
	assert_float(h_m0.global_position.z).override_failure_message(
		"partial reserve model must stay on the table while return grace is still open").is_less(0.60)

	# Return grace expires: no separate scan moves the squad yet; host still cannot pick it up.
	await _wait_grace_timeout(hnet, 2, 3000)
	assert_float(h_m0.global_position.z).override_failure_message(
		"nothing moves before the handover judge refuses").is_less(0.60)
	assert_bool(await _press_model(room, hmain, h_m0)).is_false()
	await _release_mouse(hmain, h_m0.global_position)
	assert_bool(await _press_model(room, hmain, h_m1)).is_false()
	await _release_mouse(hmain, h_m1.global_position)

	# Host presses Done: the close judge refuses on the partial Ambush squad, returns it to its tray, logs once, re-asks, and enters PLAYING.
	Facade.clear_toast(hmain)
	var btn2 := Facade.deploy_panel_btn2(hmain)
	assert_object(btn2).is_not_null()
	btn2.pressed.emit()
	await E2EBoot.settle(get_tree(), 8)
	assert_vector(h_m0.global_position).override_failure_message(
		"Done judge must return the absent partner's partial reserve model to its tray").is_equal_approx(m0_tray, Vector3(0.01, 0.01, 0.01))
	assert_vector(w_m0.global_position).override_failure_message(
		"watcher must see the partial reserve model return to its tray").is_equal_approx(m0_tray, Vector3(0.01, 0.01, 0.01))
	assert_vector(h_m1.global_position).is_equal_approx(m1_tray, Vector3(0.01, 0.01, 0.01))
	var log_low := Facade.log_text(hmain).to_lower()
	assert_bool("partnerambush" in log_low and "tray" in log_low and "reserve" in log_low).override_failure_message(
		"battle log must note the partial reserve squad returning to the tray, got:\n%s" % Facade.log_text(hmain)).is_true()
	assert_str(Facade.toast_text(hmain)).override_failure_message(
		"Done must not refuse for the absent partner's returned Ambush squad").is_empty()
	assert_int(hmain.opr_army_manager.game_phase).override_failure_message(
		"Done must finish deployment into PLAYING once the partial Ambush squad returned to reserve").is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(SoloController.unit_in_reserve(u_ambush["h"])).is_true()


func test_ambush_phase_one_returns_absent_partners_refused_reserve_squad_and_keeps_accepted_one() -> void:
	var room := await _boot_room(true, true)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var u_h1 := _mirror_unit(room, 1, "u_amb_h1", "DefHost", Vector3(-0.20, 0.0, 0.90))
	_mirror_unit(room, 2, "u_amb_p1", "DefPartnerMain", Vector3(0.0, 0.0, 0.90))
	var bad_t0 := Vector3(0.25, 0.0, 0.90)
	var bad_t1 := Vector3(0.35, 0.0, 0.90)
	var ok_t0 := Vector3(0.50, 0.0, 0.90)
	var ok_t1 := Vector3(0.60, 0.0, 0.90)
	var u_bad := _mirror_unit(room, 2, "u_amb_bad", "PartnerAmbushEdge", bad_t0, ["Ambush"], [bad_t1])
	var u_ok := _mirror_unit(room, 2, "u_amb_ok", "PartnerAmbushLegal", ok_t0, ["Ambush"], [ok_t1])
	_mirror_unit(room, 3, "u_amb_ai1", "AtkAI1", Vector3(-0.10, 0.0, -0.90))
	_mirror_unit(room, 3, "u_amb_ai2", "AtkAI2", Vector3(0.10, 0.0, -0.90))

	await Facade.start_mission_deploy(hmain, "ambush", {"attacker": 3, "defender": 1}, "neg_z")
	await E2EBoot.settle(get_tree(), 4)
	Facade.set_human_deploy(hmain)
	Facade.clear_log(hmain)
	assert_bool(SoloController.unit_in_reserve(u_bad["h"])).is_true()
	assert_bool(SoloController.unit_in_reserve(u_ok["h"])).is_true()

	# Guest drops BOTH models of u_bad on clear ground, close together, one just outside the defender zone (z < 0.3048).
	var bad_in := Vector3(0.25, 0.0, 0.35)
	var bad_out := Vector3(0.25, 0.0, 0.28)
	var ok_p0 := Vector3(0.05, 0.0, 0.45)
	var ok_p1 := Vector3(0.12, 0.0, 0.45)
	assert_bool(await _drag_model_to(room, gmain, u_bad["g"].models[0].node, bad_in)).is_true()
	assert_bool(await _drag_model_to(room, gmain, u_bad["g"].models[1].node, bad_out)).is_true()
	# Guest also drops BOTH models of u_ok cleanly inside the defender zone.
	assert_bool(await _drag_model_to(room, gmain, u_ok["g"].models[0].node, ok_p0)).is_true()
	assert_bool(await _drag_model_to(room, gmain, u_ok["g"].models[1].node, ok_p1)).is_true()
	await E2EBoot.settle(get_tree(), 4)
	var hb0: Node3D = u_bad["h"].models[0].node
	var hb1: Node3D = u_bad["h"].models[1].node
	var wb0: Node3D = u_bad["w"].models[0].node
	var wb1: Node3D = u_bad["w"].models[1].node
	var ho0: Node3D = u_ok["h"].models[0].node
	var ho1: Node3D = u_ok["h"].models[1].node
	await _wait_node_near(hb0, bad_in)
	await _wait_node_near(hb1, bad_out)
	await _wait_node_near(ho0, ok_p0)
	assert_float(Vector2(hb0.global_position.x - bad_in.x, hb0.global_position.z - bad_in.z).length()).is_less(0.05)
	assert_float(Vector2(hb1.global_position.x - bad_out.x, hb1.global_position.z - bad_out.z).length()).is_less(0.05)
	assert_float(Vector2(ho0.global_position.x - ok_p0.x, ho0.global_position.z - ok_p0.z).length()).is_less(0.05)

	# Guest disconnects before pressing Unit placed; after grace expires, host cannot pick up u_bad, places own defender, and presses Unit placed.
	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 0.50)
	assert_bool(hnet.seats_away.has(2)).is_true()
	assert_float(hb0.global_position.z).is_less(0.60)
	await _wait_grace_timeout(hnet, 2, 3000)

	assert_bool(await _press_model(room, hmain, hb0)).is_false()
	await _release_mouse(hmain, hb0.global_position)
	assert_bool(await _drag_model_to(room, hmain, u_h1["h"].models[0].node, Vector3(-0.20, 0.0, 0.45))).is_true()
	Facade.clear_toast(hmain)
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 6)

	# Handover judge itself returns outside-zone u_bad whole to tray (host & watcher), keeps accepted u_ok, logs once, and accepts handover.
	assert_vector(hb0.global_position).override_failure_message(
		"handover judge must return both models of the absent partner's outside-zone reserve squad to the tray").is_equal_approx(bad_t0, Vector3(0.01, 0.01, 0.01))
	assert_vector(hb1.global_position).is_equal_approx(bad_t1, Vector3(0.01, 0.01, 0.01))
	assert_vector(wb0.global_position).override_failure_message(
		"watcher must see both models of the refused reserve squad return to the tray").is_equal_approx(bad_t0, Vector3(0.01, 0.01, 0.01))
	assert_vector(wb1.global_position).is_equal_approx(bad_t1, Vector3(0.01, 0.01, 0.01))
	assert_float(Vector2(ho0.global_position.x - ok_p0.x, ho0.global_position.z - ok_p0.z).length()).override_failure_message(
		"whole reserve squad accepted by the handover must stay on the table").is_less(0.05)
	assert_float(Vector2(ho1.global_position.x - ok_p1.x, ho1.global_position.z - ok_p1.z).length()).is_less(0.05)
	var log_low := Facade.log_text(hmain).to_lower()
	assert_bool("partnerambushedge" in log_low and "tray" in log_low and "reserve" in log_low).override_failure_message(
		"battle log must note the refused reserve squad returning to the tray, got:\n%s" % Facade.log_text(hmain)).is_true()
	assert_str(Facade.toast_text(hmain)).override_failure_message(
		"Unit placed must not refuse for the absent partner's returned outside-zone reserve squad").is_empty()
	var fsm: Dictionary = Facade.deploy_fsm(hmain)
	assert_bool((fsm.get("human_placed", {}) as Dictionary).has("u_amb_h1")).is_true()
	assert_bool((fsm.get("human_placed", {}) as Dictionary).has("u_amb_ok")).override_failure_message(
		"legally placed whole Ambush squad must be accepted on handover").is_true()
	assert_bool(SoloController.unit_in_reserve(u_ok["h"])).is_false()
	assert_bool((fsm.get("human_placed", {}) as Dictionary).has("u_amb_bad")).is_false()
	assert_bool(SoloController.unit_in_reserve(u_bad["h"])).is_true()


func test_vip_escort_scout_step_keeps_absent_partners_whole_ambush_squad_where_it_stands() -> void:
	var room := await _boot_room(true, true)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var u_h_ord := _mirror_unit(room, 1, "u_vip_h_ord", "AtkHostOrd", Vector3(-0.40, 0.0, 0.90))
	var u_h_scout := _mirror_unit(room, 1, "u_vip_h_scout", "AtkHostScout", Vector3(-0.20, 0.0, 0.90), ["Scout"])
	var amb_t0 := Vector3(0.30, 0.0, 0.90)
	var amb_t1 := Vector3(0.40, 0.0, 0.90)
	var u_g_amb := _mirror_unit(room, 2, "u_vip_g_amb", "AtkGuestAmbush", amb_t0, ["Ambush"], [amb_t1])
	var u_ai_def := _mirror_unit(room, 3, "u_vip_ai_def", "DefAI", Vector3(0.0, 0.0, -0.30))

	await Facade.start_mission_deploy(hmain, "vip_escort", {"attacker": 1, "defender": 3}, "neg_z")
	await E2EBoot.settle(get_tree(), 6)
	var ai_pos := Vector3(0.0, 0.0, -0.35)
	for k in ["h", "g", "w"]:
		u_ai_def[k].models[0].node.global_position = ai_pos
	# Complete attacker main phase with host's ordinary unit >12" from defender -> enters Scout step.
	var ord_spot := Vector3(-0.65, 0.0, 0.45)
	assert_bool(await _drag_model_to(room, hmain, u_h_ord["h"].models[0].node, ord_spot)).is_true()
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await _wait_deploy_phase(hmain, "scout")
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"fixture: VIP Escort must advance into the Scout step after attacker main phase").is_equal("scout")
	assert_bool(SoloController.unit_in_reserve(u_g_amb["h"])).is_true()

	# In Scout step: host places Scout legally (>12" from defender); guest drops whole non-Scout Ambush squad legally (>12" from defender).
	var scout_spot := Vector3(-0.55, 0.0, 0.45)
	assert_bool(await _drag_model_to(room, hmain, u_h_scout["h"].models[0].node, scout_spot)).is_true()
	var drop0 := Vector3(-0.35, 0.0, 0.45)
	var drop1 := Vector3(-0.29, 0.0, 0.45)
	assert_bool(await _drag_model_to(room, gmain, u_g_amb["g"].models[0].node, drop0)).is_true()
	assert_bool(await _drag_model_to(room, gmain, u_g_amb["g"].models[1].node, drop1)).is_true()
	await E2EBoot.settle(get_tree(), 4)
	var h0: Node3D = u_g_amb["h"].models[0].node
	var h1: Node3D = u_g_amb["h"].models[1].node
	var w0: Node3D = u_g_amb["w"].models[0].node
	await _wait_node_near(h0, drop0)
	await _wait_node_near(h1, drop1)
	assert_float(Vector2(h0.global_position.x - drop0.x, h0.global_position.z - drop0.z).length()).is_less(0.05)
	assert_bool(absf(h0.global_position.x) < 0.85 and absf(h0.global_position.z) < 0.55).override_failure_message(
		"fixture: Ambush squad must stand on the table, got %s" % str(h0.global_position)).is_true()
	assert_float(h0.global_position.distance_to(ai_pos)).override_failure_message(
		"fixture: legal Ambush squad must stand >12\" from AI defender").is_greater(0.35)

	# Guest disconnects before Done and grace expires: whole legal Ambush squad stays where it stands and deploys as today!
	Facade.clear_log(hmain)
	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 0.50)
	await _wait_grace_timeout(hnet, 2, 3000)

	var close_btn := Facade.deploy_panel_btn2(hmain) if Facade.deploy_panel_btn2(hmain) != null and Facade.deploy_panel_btn2(hmain).visible else Facade.deploy_panel_btn1(hmain)
	assert_object(close_btn).is_not_null()
	close_btn.pressed.emit()
	await E2EBoot.settle(get_tree(), 8)
	assert_int(hmain.opr_army_manager.game_phase).override_failure_message(
		"VIP Escort Scout Done must finish into PLAYING").is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_float(Vector2(h0.global_position.x - drop0.x, h0.global_position.z - drop0.z).length()).override_failure_message(
		"whole non-Scout Ambush squad in VIP Escort Scout step must stay where it stands (not returned to tray)").is_less(0.05)
	assert_float(Vector2(h1.global_position.x - drop1.x, h1.global_position.z - drop1.z).length()).is_less(0.05)
	assert_float(Vector2(w0.global_position.x - drop0.x, w0.global_position.z - drop0.z).length()).is_less(0.05)
	assert_bool(SoloController.unit_in_reserve(u_g_amb["h"])).override_failure_message(
		"whole non-Scout Ambush squad kept on table must be released onto the field at battle start").is_false()
	assert_bool("returned to the tray" in Facade.log_text(hmain).to_lower()).override_failure_message(
		"battle log must not report returning the untouched VIP Escort Ambush squad, got:\n%s" % Facade.log_text(hmain)).is_false()


func test_wide_140mm_reserve_squad_in_first_tray_row_finishes_done_without_looping() -> void:
	# Six loose 140 mm (radius 70 mm) Ambush models in the first tray row: the inner model sits
	# 62.8 mm beyond the table edge (x = 0.9144 + 0.0628 = 0.9772), so its base reaches 7.2 mm
	# over the table edge while still standing at its import place.
	var first_row: Array = []
	for i in 6:
		first_row.append(Vector3(0.9772 + float(i) * 0.148, 0.0, 0.0))

	# 1. Untouched at import places: stays in reserve, ONE Done finishes with 0 return log lines.
	var room := await _boot_room(true)
	var hmain: Node = room["hmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	_mirror_unit(room, 1, "u_host_w1", "HostGuard", Vector3(-0.20, 0.0, 0.45))
	_mirror_unit(room, 2, "u_part_w1", "PartnerGuard", Vector3(0.05, 0.0, 0.45))
	var u_wide := _mirror_unit(room, 2, "u_wide_1", "WideAmbushSix", first_row[0], ["Ambush"], first_row.slice(1), 140)
	_mirror_unit(room, 3, "u_ai_w1", "NachtOne", Vector3(0.0, 0.0, -0.90))

	await Facade.deploy_begin_side(hmain, "neg_z", false)
	Facade.set_human_deploy(hmain)
	Facade.clear_log(hmain)
	assert_bool(SoloController.unit_in_reserve(u_wide["h"])).is_true()
	assert_bool(DeployRest.over_table(u_wide["h"].models[0], hmain)).override_failure_message(
		"fixture: inner 140 mm tray model must overhang the table edge by 7.2 mm").is_true()

	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 0.50)
	await _wait_grace_timeout(hnet, 2, 3000)
	assert_bool(SoloController.waits_off_table(u_wide["h"])).is_false()
	Facade.clear_toast(hmain)
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 8)
	assert_str(Facade.toast_text(hmain)).is_empty()
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(SoloController.unit_in_reserve(u_wide["h"])).is_true()
	assert_bool(SoloController.waits_off_table(u_wide["h"])).is_true()
	var return_lines_1: int = Array(Facade.log_text(hmain).split("\n")).filter(
		func(l: Variant) -> bool: return "returned to the tray" in str(l).to_lower()).size()
	assert_int(return_lines_1).is_equal(0)

	# 2. Guest drops that overhanging inner 140 mm model onto the table, leaves the other 5 at
	# import spots, disconnects, grace expires -> ONE Done returns it once, logs once, and finishes.
	await after_test()
	before_test()
	var room2 := await _boot_room(true, true)
	var hmain2: Node = room2["hmain"]
	var gmain2: Node = room2["gmain"]
	var hnet2: WiredNet = room2["hnet"]
	var gnet2: WiredNet = room2["gnet"]
	_mirror_unit(room2, 1, "u_host_w2", "HostGuard", Vector3(-0.20, 0.0, 0.45))
	_mirror_unit(room2, 2, "u_part_w2", "PartnerGuard", Vector3(0.05, 0.0, 0.45))
	var u_wide2 := _mirror_unit(room2, 2, "u_wide_2", "WideAmbushSix", first_row[0], ["Ambush"], first_row.slice(1), 140)
	_mirror_unit(room2, 3, "u_ai_w2", "NachtOne", Vector3(0.0, 0.0, -0.90))

	await Facade.deploy_begin_side(hmain2, "neg_z", false)
	Facade.set_human_deploy(hmain2)
	Facade.clear_log(hmain2)
	assert_bool(await _drag_model_to(room2, gmain2, u_wide2["g"].models[0].node, Vector3(0.35, 0.0, 0.45))).is_true()
	await E2EBoot.settle(get_tree(), 4)

	gnet2.connected = false
	Facade.disconnect_with_short_grace(hnet2, 42, 2, 0.50)
	await _wait_grace_timeout(hnet2, 2, 3000)
	Facade.clear_toast(hmain2)
	Facade.deploy_panel_btn2(hmain2).pressed.emit()
	await E2EBoot.settle(get_tree(), 8)
	assert_vector(u_wide2["h"].models[0].node.global_position).is_equal_approx(first_row[0], Vector3(0.01, 0.01, 0.01))
	assert_vector(u_wide2["w"].models[0].node.global_position).is_equal_approx(first_row[0], Vector3(0.01, 0.01, 0.01))
	assert_str(Facade.toast_text(hmain2)).is_empty()
	assert_int(hmain2.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	var return_lines_2: int = Array(Facade.log_text(hmain2).split("\n")).filter(
		func(l: Variant) -> bool: return "returned to the tray" in str(l).to_lower()).size()
	assert_int(return_lines_2).override_failure_message(
		"Done must return the overhanging 140 mm reserve model exactly once, got %d log lines:\n%s" % [return_lines_2, Facade.log_text(hmain2)]).is_equal(1)


func test_ten_100mm_overflow_interrupted_block_whole_legal_and_two_squads_in_one_press() -> void:
	# 1. Ten loose 100 mm Ambush bases in one row: 8 outside/over edge, 9 and 10 inside the table
	# edge at their import places, plus a wholly legally placed Ambush squad AND a second partial
	# Ambush squad AND an interrupted-partner check before grace expires.
	var row10: Array = []
	for i in 10:
		# Models 0..7 sit outside x = 0.9144 (at 1.72..0.964), models 8 and 9 sit inside (0.856, 0.748).
		row10.append(Vector3(1.720 - float(i) * 0.108, 0.0, 0.10))
	var room := await _boot_room(true, true)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	_mirror_unit(room, 1, "u_h_r8", "HostGuard", Vector3(-0.20, 0.0, 0.45))
	_mirror_unit(room, 2, "u_p_r8", "PartnerGuard", Vector3(0.05, 0.0, 0.45))
	var u_ten := _mirror_unit(room, 2, "u_ten100", "TenHundredAmbush", row10[0], ["Ambush"], row10.slice(1), 100)
	var u_two_a := _mirror_unit(room, 2, "u_two_a", "PartialOne", Vector3(0.25, 0.0, 0.90), ["Ambush"], [Vector3(0.35, 0.0, 0.90)])
	var u_two_b := _mirror_unit(room, 2, "u_two_b", "PartialTwo", Vector3(0.45, 0.0, 0.90), ["Ambush"], [Vector3(0.55, 0.0, 0.90)])
	var u_whole := _mirror_unit(room, 2, "u_whole_ok", "WholeLegalAmbush", Vector3(0.65, 0.0, 0.90), ["Ambush"], [Vector3(0.75, 0.0, 0.90)])
	_mirror_unit(room, 3, "u_ai_r8", "NachtOne", Vector3(0.0, 0.0, -0.90))

	await Facade.deploy_begin_side(hmain, "neg_z", false)
	Facade.set_human_deploy(hmain)
	Facade.clear_log(hmain)

	# Guest drops 1 of 2 from PartialOne, 1 of 2 from PartialTwo, and BOTH models of WholeLegalAmbush legally.
	assert_bool(await _drag_model_to(room, gmain, u_two_a["g"].models[0].node, Vector3(0.25, 0.0, 0.45))).is_true()
	assert_bool(await _drag_model_to(room, gmain, u_two_b["g"].models[0].node, Vector3(0.45, 0.0, 0.45))).is_true()
	assert_bool(await _drag_model_to(room, gmain, u_whole["g"].models[0].node, Vector3(-0.40, 0.0, 0.45))).is_true()
	assert_bool(await _drag_model_to(room, gmain, u_whole["g"].models[1].node, Vector3(-0.35, 0.0, 0.45))).is_true()
	await E2EBoot.settle(get_tree(), 4)

	# While partner is ONLY INTERRUPTED (inside grace), their squads still block and stay untouched.
	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 0.50)
	assert_bool(hnet.seats_away.has(2)).is_true()
	assert_bool(SoloController.waits_off_table(u_two_a["h"])).override_failure_message(
		"interrupted partner's partial reserve squad must still block during grace").is_false()
	assert_bool(SoloController.waits_off_table(u_ten["h"])).is_false()

	# Once grace expires, ONE press of Done ends the phase:
	# - TenHundredAmbush stays in reserve with 0 movement / 0 log lines;
	# - PartialOne and PartialTwo both return visually to their import places (2 log lines);
	# - WholeLegalAmbush stays deployed on the table (ambush_reserve = false).
	await _wait_grace_timeout(hnet, 2, 3000)
	Facade.clear_toast(hmain)
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 8)
	assert_str(Facade.toast_text(hmain)).is_empty()
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(SoloController.unit_in_reserve(u_ten["h"])).is_true()
	assert_bool(SoloController.unit_in_reserve(u_two_a["h"])).is_true()
	assert_bool(SoloController.unit_in_reserve(u_two_b["h"])).is_true()
	assert_bool(SoloController.unit_in_reserve(u_whole["h"])).override_failure_message(
		"wholly and legally placed reserve squad must be deployed on Done").is_false()
	assert_vector(u_two_a["h"].models[0].node.global_position).is_equal_approx(Vector3(0.25, 0.0, 0.90), Vector3(0.01, 0.01, 0.01))
	assert_vector(u_two_b["h"].models[0].node.global_position).is_equal_approx(Vector3(0.45, 0.0, 0.90), Vector3(0.01, 0.01, 0.01))
	assert_vector(u_two_a["w"].models[0].node.global_position).is_equal_approx(Vector3(0.25, 0.0, 0.90), Vector3(0.01, 0.01, 0.01))
	assert_vector(u_two_b["w"].models[0].node.global_position).is_equal_approx(Vector3(0.45, 0.0, 0.90), Vector3(0.01, 0.01, 0.01))
	var log_text := Facade.log_text(hmain).to_lower()
	assert_bool("tenhundredambush" in log_text and "returned to the tray" in log_text and "tenhundredambush unable to deploy" in log_text).is_false()
	var ret_lines: int = Array(log_text.split("\n")).filter(
		func(l: Variant) -> bool: return "returned to the tray" in str(l)).size()
	assert_int(ret_lines).override_failure_message(
		"expected 2 return lines (PartialOne + PartialTwo, 0 for untouched TenHundredAmbush), got %d:\n%s" % [ret_lines, Facade.log_text(hmain)]).is_equal(2)

	# 2. A Regiment block with Ambush placed half over the table edge: ONE press of Done parks its
	# tray back at its import middle (host + watcher), logs once, and finishes into PLAYING.
	await after_test()
	before_test()
	var room2 := await _boot_room(true, true)
	var hmain2: Node = room2["hmain"]
	var hnet2: WiredNet = room2["hnet"]
	var gnet2: WiredNet = room2["gnet"]
	_mirror_unit(room2, 1, "u_h_blk", "HostGuard", Vector3(-0.20, 0.0, 0.45))
	_mirror_unit(room2, 2, "u_p_blk", "PartnerGuard", Vector3(0.05, 0.0, 0.45))
	var blk_home := Vector3(1.25, 0.0, 0.0)
	var u_blk := _mirror_unit(room2, 2, "u_blk_amb", "AmbushBlock", blk_home + Vector3(-0.02, 0.0, 0.0), ["Ambush"], [blk_home + Vector3(0.02, 0.0, 0.0)])
	_mirror_unit(room2, 3, "u_ai_blk", "NachtOne", Vector3(0.0, 0.0, -0.90))
	var tray_nid := _next_nid + 1
	_next_nid += 1
	var trays := {}
	for k in ["h", "g", "w"]:
		var m: Node = room2[k + "main"]
		var gu: GameUnit = u_blk[k]
		var tray := RegimentTray.new()
		tray.name = "AmbushBlockTray"
		m.object_manager.add_child(tray)
		tray.set_meta("network_id", tray_nid)
		tray.set_meta("opr_unit_id", gu.unit_id)
		tray.set_meta("opr_player_id", 2)
		tray.set_meta("game_unit", gu)
		tray.global_position = blk_home
		for mi: ModelInstance in gu.models:
			var offset: Vector3 = mi.node.global_position - blk_home
			mi.node.reparent(tray, false)
			mi.node.position = offset
			mi.node.set_meta(RegimentTray.MEMBER_META, true)
		var reg := Regiment.new()
		reg.game_unit = gu
		reg.tray = tray
		m.opr_army_manager.regiments[gu.unit_id] = reg
		trays[k] = tray

	await Facade.deploy_begin_side(hmain2, "neg_z", false)
	Facade.set_human_deploy(hmain2)
	Facade.clear_log(hmain2)
	# Place the block straddling the +X table edge (model 0 inside x=0.8944, model 1 outside x=0.9344 -> 1 of 2 on table).
	var edge_spot := Vector3(0.9144, 0.0, 0.0)
	for k in ["h", "g", "w"]:
		(trays[k] as Node3D).global_position = edge_spot
	gnet2.connected = false
	Facade.disconnect_with_short_grace(hnet2, 42, 2, 0.50)
	await _wait_grace_timeout(hnet2, 2, 3000)
	Facade.clear_toast(hmain2)
	Facade.deploy_panel_btn2(hmain2).pressed.emit()
	await E2EBoot.settle(get_tree(), 8)
	assert_str(Facade.toast_text(hmain2)).is_empty()
	assert_int(hmain2.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(SoloController.unit_in_reserve(u_blk["h"])).is_true()
	assert_vector((trays["h"] as Node3D).global_position).is_equal_approx(blk_home, Vector3(0.01, 0.01, 0.01))
	assert_vector((trays["w"] as Node3D).global_position).is_equal_approx(blk_home, Vector3(0.01, 0.01, 0.01))
	var blk_ret: int = Array(Facade.log_text(hmain2).split("\n")).filter(
		func(l: Variant) -> bool: return "ambushblock" in str(l).to_lower() and "returned to the tray" in str(l).to_lower()).size()
	assert_int(blk_ret).is_equal(1)


func test_stacked_absent_reserve_blocks_during_grace_then_clears_host_guard_in_one_press() -> void:
	# Both guest Ambush models wholly on the board: model 0 stacked 10 mm from HostGuard's centre,
	# model 1 clear. During grace Done still blocks on the stack with NO stamp; after grace ONE
	# Done stamps + parks the absent reserve squad, clears HostGuard, and finishes into PLAYING.
	var room := await _boot_room(true, true)
	var hmain: Node = room["hmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var hg_pos := Vector3(-0.20, 0.0, 0.45)
	_mirror_unit(room, 1, "u_h_stk", "HostGuard", hg_pos)
	_mirror_unit(room, 2, "u_p_stk", "PartnerGuard", Vector3(0.05, 0.0, 0.45))
	var amb_t0 := Vector3(0.30, 0.0, 0.90)
	var amb_t1 := Vector3(0.40, 0.0, 0.90)
	var u_stk := _mirror_unit(room, 2, "u_g_stk", "StackedAmbush", amb_t0, ["Ambush"], [amb_t1])
	_mirror_unit(room, 3, "u_ai_stk", "NachtOne", Vector3(0.0, 0.0, -0.90))

	await Facade.deploy_begin_side(hmain, "neg_z", false)
	Facade.set_human_deploy(hmain)
	Facade.clear_log(hmain)

	# Stack model 0 at 10 mm from HostGuard's centre (as e2e_deploy_drop_refused_test.gd), model 1 clear.
	var stack_p0 := hg_pos + Vector3(0.010, 0.0, 0.0)
	var stack_p1 := hg_pos + Vector3(0.080, 0.0, 0.0)
	for k in ["h", "g", "w"]:
		u_stk[k].models[0].node.global_position = stack_p0
		u_stk[k].models[1].node.global_position = stack_p1

	# Disconnect seat 2 and press Done DURING grace: must still refuse HostGuard and stamp nothing.
	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 0.50)
	assert_bool(hnet.seats_away.has(2)).is_true()
	Facade.clear_toast(hmain)
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_str(Facade.toast_text(hmain).to_lower()).override_failure_message(
		"Done during grace must still refuse the stacked HostGuard, got toast '%s'" % Facade.toast_text(hmain)).contains("stands on top of")
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_bool(SoloController.waits_off_table(u_stk["h"])).override_failure_message(
		"Done during grace must NOT stamp waits_off_table").is_false()
	assert_vector(u_stk["h"].models[0].node.global_position).is_equal_approx(stack_p0, Vector3(0.005, 0.005, 0.005))

	# Once grace expires, ONE press of Done stamps + returns StackedAmbush, clears HostGuard, and enters PLAYING.
	await _wait_grace_timeout(hnet, 2, 3000)
	Facade.clear_toast(hmain)
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 8)
	assert_str(Facade.toast_text(hmain)).override_failure_message(
		"ONE Done after grace must clear HostGuard and finish without toast, got '%s'" % Facade.toast_text(hmain)).is_empty()
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(SoloController.unit_in_reserve(u_stk["h"])).is_true()
	assert_bool(SoloController.unit_in_reserve(u_stk["w"])).is_true()
	assert_bool(SoloController.waits_off_table(u_stk["h"])).is_true()
	assert_bool(SoloController.waits_off_table(u_stk["w"])).override_failure_message(
		"watcher must receive the waits_off_table stamp with the reserve flag").is_true()
	assert_vector(u_stk["h"].models[0].node.global_position).is_equal_approx(amb_t0, Vector3(0.01, 0.01, 0.01))
	assert_vector(u_stk["h"].models[1].node.global_position).is_equal_approx(amb_t1, Vector3(0.01, 0.01, 0.01))
	assert_vector(u_stk["w"].models[0].node.global_position).is_equal_approx(amb_t0, Vector3(0.01, 0.01, 0.01))
	assert_vector(u_stk["w"].models[1].node.global_position).is_equal_approx(amb_t1, Vector3(0.01, 0.01, 0.01))
	var ret_cnt: int = Array(Facade.log_text(hmain).split("\n")).filter(
		func(l: Variant) -> bool: return "stackedambush" in str(l).to_lower() and "returned to the tray" in str(l).to_lower()).size()
	assert_int(ret_cnt).is_equal(1)


func test_scout_step_over_edge_and_partial_reserve_keep_flag_across_playing_save_load_and_manual_arrival() -> void:
	# 1. VIP Escort Scout step with non-Scout Ambush centres at x=0.850 and x=0.910, z=0.45 (outer
	#    32 mm base crosses 0.9144 m edge): ONE Done stamps + parks it, PLAYING keeps reserve flag
	#    and import places, save/load preserves the stamp, and confirming a manually opened arrival
	#    prompt for seat 2 clears the stamp and reserve flag (in-play remote takeover stays outside).
	var room := await _boot_room(true, true)
	var hmain: Node = room["hmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var u_h_ord := _mirror_unit(room, 1, "u_sc_ord", "AtkHostOrd", Vector3(-0.40, 0.0, 0.90))
	var u_h_scout := _mirror_unit(room, 1, "u_sc_sct", "AtkHostScout", Vector3(-0.20, 0.0, 0.90), ["Scout"])
	var amb_t0 := Vector3(0.30, 0.0, 0.90)
	var amb_t1 := Vector3(0.40, 0.0, 0.90)
	var u_g_amb := _mirror_unit(room, 2, "u_sc_edge", "ScoutStepEdgeAmbush", amb_t0, ["Ambush"], [amb_t1])
	var u_ai_def := _mirror_unit(room, 3, "u_sc_ai", "DefAI", Vector3(0.0, 0.0, -0.30))

	await Facade.start_mission_deploy(hmain, "vip_escort", {"attacker": 1, "defender": 3}, "neg_z")
	await E2EBoot.settle(get_tree(), 6)
	var ai_pos := Vector3(0.0, 0.0, -0.35)
	for k in ["h", "g", "w"]:
		u_ai_def[k].models[0].node.global_position = ai_pos
	assert_bool(await _drag_model_to(room, hmain, u_h_ord["h"].models[0].node, Vector3(-0.65, 0.0, 0.45))).is_true()
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await _wait_deploy_phase(hmain, "scout")
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("scout")

	assert_bool(await _drag_model_to(room, hmain, u_h_scout["h"].models[0].node, Vector3(-0.55, 0.0, 0.45))).is_true()
	for k in ["h", "g", "w"]:
		u_g_amb[k].models[0].node.global_position = Vector3(0.850, 0.0, 0.45)
		u_g_amb[k].models[1].node.global_position = Vector3(0.910, 0.0, 0.45)

	Facade.clear_log(hmain)
	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 0.50)
	await _wait_grace_timeout(hnet, 2, 3000)

	var close_btn := Facade.deploy_panel_btn2(hmain) if Facade.deploy_panel_btn2(hmain) != null and Facade.deploy_panel_btn2(hmain).visible else Facade.deploy_panel_btn1(hmain)
	close_btn.pressed.emit()
	await E2EBoot.settle(get_tree(), 8)
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(SoloController.unit_in_reserve(u_g_amb["h"])).override_failure_message(
		"after PLAYING, outer-edge Ambush squad must keep its reserve flag").is_true()
	assert_bool(SoloController.unit_in_reserve(u_g_amb["w"])).is_true()
	assert_bool(SoloController.waits_off_table(u_g_amb["h"])).is_true()
	assert_bool(SoloController.waits_off_table(u_g_amb["w"])).is_true()
	assert_vector(u_g_amb["h"].models[0].node.global_position).is_equal_approx(amb_t0, Vector3(0.01, 0.01, 0.01))
	assert_vector(u_g_amb["h"].models[1].node.global_position).is_equal_approx(amb_t1, Vector3(0.01, 0.01, 0.01))
	assert_vector(u_g_amb["w"].models[0].node.global_position).is_equal_approx(amb_t0, Vector3(0.01, 0.01, 0.01))
	assert_vector(u_g_amb["w"].models[1].node.global_position).is_equal_approx(amb_t1, Vector3(0.01, 0.01, 0.01))
	var edge_ret: int = Array(Facade.log_text(hmain).split("\n")).filter(
		func(l: Variant) -> bool: return "scoutstepedgeambush" in str(l).to_lower() and "returned to the tray" in str(l).to_lower()).size()
	assert_int(edge_ret).is_equal(1)

	# Save and load between Done and Round 2 arrival: stamp, reserve flag, and import places survive.
	var save_path := "user://coop_510_r9_waits_off_table.nml"
	assert_int(hmain.save_manager.save_game(save_path)).is_equal(OK)
	assert_int(await hmain.save_manager.load_game(save_path)).is_equal(OK)
	await E2EBoot.settle(get_tree(), 4)
	var loaded: GameUnit = hmain.opr_army_manager.get_game_unit_by_id("u_sc_edge")
	assert_object(loaded).is_not_null()
	assert_bool(SoloController.unit_in_reserve(loaded)).override_failure_message(
		"loaded reserve squad must keep ambush_reserve after save/load").is_true()
	assert_bool(SoloController.waits_off_table(loaded)).override_failure_message(
		"loaded reserve squad must keep waits_off_table stamp after save/load").is_true()
	assert_vector(loaded.models[0].node.global_position).is_equal_approx(amb_t0, Vector3(0.01, 0.01, 0.01))
	assert_vector(loaded.models[1].node.global_position).is_equal_approx(amb_t1, Vector3(0.01, 0.01, 0.01))

	# Manual arrival confirmation (opens seat 2's inner prompt directly; in-play takeover stays outside):
	# placing both models on the table and confirming clears waits_off_table and ambush_reserve.
	hmain.opr_army_manager.current_round = 2
	Facade.open_ambush_arrival(hmain, 2, 2, [loaded])
	await E2EBoot.settle(get_tree(), 4)
	loaded.models[0].node.global_position = Vector3(-0.30, 0.0, 0.45)
	loaded.models[1].node.global_position = Vector3(-0.24, 0.0, 0.45)
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 6)
	assert_bool(SoloController.unit_in_reserve(loaded)).override_failure_message(
		"confirmed arrival must clear ambush_reserve").is_false()
	assert_bool(SoloController.waits_off_table(loaded)).override_failure_message(
		"confirmed arrival must erase waits_off_table stamp").is_false()
	assert_int(int(loaded.unit_properties.get("ambush_arrived_round", 0))).is_equal(2)

	# 2. Only ONE model dropped in the Scout step: ONE Done returns it, logs once, and keeps reserve across PLAYING.
	await after_test()
	before_test()
	var room2 := await _boot_room(true, true)
	var hmain2: Node = room2["hmain"]
	var gmain2: Node = room2["gmain"]
	var hnet2: WiredNet = room2["hnet"]
	var gnet2: WiredNet = room2["gnet"]
	var u_h_ord2 := _mirror_unit(room2, 1, "u_sc2_ord", "AtkHostOrd2", Vector3(-0.40, 0.0, 0.90))
	var u_h_scout2 := _mirror_unit(room2, 1, "u_sc2_sct", "AtkHostScout2", Vector3(-0.20, 0.0, 0.90), ["Scout"])
	var p_t0 := Vector3(0.30, 0.0, 0.90)
	var p_t1 := Vector3(0.40, 0.0, 0.90)
	var u_g_one := _mirror_unit(room2, 2, "u_sc2_one", "ScoutStepOneModel", p_t0, ["Ambush"], [p_t1])
	var u_ai_def2 := _mirror_unit(room2, 3, "u_sc2_ai", "DefAI2", Vector3(0.0, 0.0, -0.30))

	await Facade.start_mission_deploy(hmain2, "vip_escort", {"attacker": 1, "defender": 3}, "neg_z")
	await E2EBoot.settle(get_tree(), 6)
	for k in ["h", "g", "w"]:
		u_ai_def2[k].models[0].node.global_position = ai_pos
	assert_bool(await _drag_model_to(room2, hmain2, u_h_ord2["h"].models[0].node, Vector3(-0.65, 0.0, 0.45))).is_true()
	Facade.deploy_panel_btn1(hmain2).pressed.emit()
	await _wait_deploy_phase(hmain2, "scout")
	assert_str(str(Facade.deploy_fsm(hmain2).get("phase", ""))).is_equal("scout")

	assert_bool(await _drag_model_to(room2, hmain2, u_h_scout2["h"].models[0].node, Vector3(-0.55, 0.0, 0.45))).is_true()
	assert_bool(await _drag_model_to(room2, gmain2, u_g_one["g"].models[0].node, Vector3(-0.35, 0.0, 0.45))).is_true()
	await E2EBoot.settle(get_tree(), 4)
	Facade.clear_log(hmain2)
	gnet2.connected = false
	Facade.disconnect_with_short_grace(hnet2, 42, 2, 0.50)
	await _wait_grace_timeout(hnet2, 2, 3000)

	var close_btn2 := Facade.deploy_panel_btn2(hmain2) if Facade.deploy_panel_btn2(hmain2) != null and Facade.deploy_panel_btn2(hmain2).visible else Facade.deploy_panel_btn1(hmain2)
	close_btn2.pressed.emit()
	await E2EBoot.settle(get_tree(), 8)
	assert_int(hmain2.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(SoloController.unit_in_reserve(u_g_one["h"])).is_true()
	assert_bool(SoloController.waits_off_table(u_g_one["h"])).is_true()
	assert_bool(SoloController.waits_off_table(u_g_one["w"])).is_true()
	assert_vector(u_g_one["h"].models[0].node.global_position).is_equal_approx(p_t0, Vector3(0.01, 0.01, 0.01))
	assert_vector(u_g_one["w"].models[0].node.global_position).is_equal_approx(p_t0, Vector3(0.01, 0.01, 0.01))
	var one_ret: int = Array(Facade.log_text(hmain2).split("\n")).filter(
		func(l: Variant) -> bool: return "scoutsteponemodel" in str(l).to_lower() and "returned to the tray" in str(l).to_lower()).size()
	assert_int(one_ret).is_equal(1)

	# 3. Returning to the seat during deployment clears waits_off_table so the unit is theirs again.
	await after_test()
	before_test()
	var room3 := await _boot_room(true, true)
	var hmain3: Node = room3["hmain"]
	var gmain3: Node = room3["gmain"]
	var hnet3: WiredNet = room3["hnet"]
	var gnet3: WiredNet = room3["gnet"]
	var u_h3 := _mirror_unit(room3, 1, "u_ret_h", "HostGuardRet", Vector3(-0.20, 0.0, 0.45))
	_mirror_unit(room3, 2, "u_ret_p", "PartnerGuardRet", Vector3(0.05, 0.0, 0.45))
	var u_a3 := _mirror_unit(room3, 2, "u_ret_a", "ReturnAmbush", Vector3(0.30, 0.0, 0.90), ["Ambush"], [Vector3(0.40, 0.0, 0.90)])
	_mirror_unit(room3, 3, "u_ret_ai", "NachtOne", Vector3(0.0, 0.0, -0.90))
	await Facade.deploy_begin_side(hmain3, "neg_z", false)
	Facade.set_human_deploy(hmain3)
	# Host's own unit overhangs the edge so Done stamps ReturnAmbush while staying in DEPLOYMENT.
	u_h3["h"].models[0].node.global_position = Vector3(0.910, 0.0, 0.45)
	gnet3.connected = false
	Facade.disconnect_with_short_grace(hnet3, 42, 2, 0.50)
	await _wait_grace_timeout(hnet3, 2, 3000)
	Facade.deploy_panel_btn2(hmain3).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_int(hmain3.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_bool(SoloController.waits_off_table(u_a3["h"])).is_true()
	assert_bool(SoloController.waits_off_table(u_a3["w"])).is_true()

	# Partner takes seat 2 again during deployment -> waits_off_table clears on host and watcher.
	gnet3.my_peer = 43
	gnet3.connected = true
	hnet3.peers_by_id.erase(42)
	hnet3.peers_by_id[43] = gnet3
	room3["wnet"].peers_by_id.erase(42)
	room3["wnet"].peers_by_id[43] = gnet3
	Facade.token_rejoin(hnet3, 43, PARTNER_TOKEN)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(SoloController.waits_off_table(u_a3["h"])).override_failure_message(
		"reclaiming the seat during deployment must erase waits_off_table on host").is_false()
	assert_bool(SoloController.waits_off_table(u_a3["w"])).override_failure_message(
		"reclaiming the seat during deployment must erase waits_off_table on watcher").is_false()
	var _g := gmain3


func test_sort_table_during_open_deployment_keeps_waits_off_table_stamp_and_done_finishes() -> void:
	# Ten 100 mm Ambush bases in one row at z = 0.45 so the last two models sit inside the board
	# at their import places. Host's own unit overhangs the edge so the first Done stamps the
	# absent partner's reserve and keeps deployment open. Sort Table must keep waits_off_table
	# alongside ambush_reserve, and the next Done (once host's own unit stands inside) must finish
	# without being refused because of those stamped models.
	var row10: Array = []
	for i in 10:
		row10.append(Vector3(1.720 - float(i) * 0.108, 0.0, 0.45))
	var room := await _boot_room(true, true)
	var hmain: Node = room["hmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var host_home := Vector3(-0.20, 0.0, 0.45)
	var u_h := _mirror_unit(room, 1, "u_srt_h", "HostGuardSort", host_home)
	_mirror_unit(room, 2, "u_srt_p", "PartnerGuardSort", Vector3(0.05, 0.0, 0.45))
	var u_ten := _mirror_unit(room, 2, "u_srt_ten", "TenHundredSort", row10[0], ["Ambush"], row10.slice(1), 100)
	_mirror_unit(room, 3, "u_srt_ai", "NachtOne", Vector3(0.0, 0.0, -0.90))

	await Facade.deploy_begin_side(hmain, "neg_z", false)
	Facade.set_human_deploy(hmain)
	u_h["h"].models[0].node.global_position = Vector3(0.910, 0.0, 0.45)
	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 0.50)
	await _wait_grace_timeout(hnet, 2, 3000)

	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_bool(SoloController.unit_in_reserve(u_ten["h"])).is_true()
	assert_bool(SoloController.waits_off_table(u_ten["h"])).is_true()

	# Sort Table while deployment stays open and guest stays disconnected; wait for glides to settle.
	Facade.sort_table(hmain)
	var deadline := Time.get_ticks_msec() + 3000
	var hnode: Node3D = u_h["h"].models[0].node
	while hnode.global_position.distance_to(host_home) > 0.01 and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(SoloController.unit_in_reserve(u_ten["h"])).is_true()
	assert_bool(SoloController.waits_off_table(u_ten["h"])).override_failure_message(
		"Sort Table during open deployment must keep waits_off_table alongside ambush_reserve").is_true()

	# Host's own model is back inside the board at host_home; Done must finish without being refused
	# for the stamped overhanging 100 mm reserve models.
	Facade.clear_toast(hmain)
	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 8)
	assert_str(Facade.toast_text(hmain)).override_failure_message(
		"Done after Sort Table must not refuse because of stamped reserve models, got '%s'" % Facade.toast_text(hmain)).is_empty()
	assert_int(hmain.opr_army_manager.game_phase).override_failure_message(
		"Done after Sort Table must finish deployment into PLAYING").is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(SoloController.unit_in_reserve(u_ten["h"])).is_true()
	assert_bool(SoloController.waits_off_table(u_ten["h"])).is_true()


func test_arriving_marked_reserve_second_model_dropped_on_first_is_pushed_off() -> void:
	# Returning partner deploys a two-model loose Ambush squad that carries waits_off_table from
	# deployment. Dropping the second model onto the first model's base must still push it off
	# (visible bases on the board stay separation obstacles even while waits_off_table is set).
	var room := await _boot_room(true)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	var t0 := Vector3(0.30, 0.0, 0.90)
	var t1 := Vector3(0.40, 0.0, 0.90)
	_mirror_unit(room, 1, "u_arr_h", "HostGuardArr", Vector3(-0.20, 0.0, 0.45))
	_mirror_unit(room, 2, "u_arr_p", "PartnerGuardArr", Vector3(0.05, 0.0, 0.45))
	var u_arr := _mirror_unit(room, 2, "u_arr_amb", "ArrivingMarked", t0, ["Ambush"], [t1])
	_mirror_unit(room, 3, "u_arr_ai", "NachtOne", Vector3(0.0, 0.0, -0.90))

	await Facade.deploy_begin_side(hmain, "neg_z", false)
	Facade.set_human_deploy(hmain)
	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 0.50)
	await _wait_grace_timeout(hnet, 2, 3000)

	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 8)
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(SoloController.unit_in_reserve(u_arr["h"])).is_true()
	assert_bool(SoloController.waits_off_table(u_arr["h"])).is_true()

	# Partner rejoins during PLAYING: waits_off_table survives into the Round 2 arrival drop.
	gnet.my_peer = 43
	gnet.connected = true
	hnet.peers_by_id.erase(42)
	hnet.peers_by_id[43] = gnet
	Facade.token_rejoin(hnet, 43, PARTNER_TOKEN)
	var sync_deadline := Time.get_ticks_msec() + 5000
	var g_unit: GameUnit = null
	while Time.get_ticks_msec() < sync_deadline:
		g_unit = gmain.opr_army_manager.get_game_unit_by_id("u_arr_amb")
		if g_unit != null and g_unit.models.size() >= 2 and g_unit.models[0].node != null and g_unit.models[1].node != null and not gmain.save_manager.is_restore_in_flight():
			break
		await get_tree().process_frame
	await E2EBoot.settle(get_tree(), 4)
	assert_object(g_unit).is_not_null()
	assert_bool(SoloController.waits_off_table(g_unit)).override_failure_message(
		"rejoined partner in PLAYING must still carry waits_off_table until arrival confirms").is_true()
	for mi: ModelInstance in g_unit.models:
		if mi.node.get_child_count() == 0:
			var col := CollisionShape3D.new()
			var cyl := CylinderShape3D.new()
			cyl.radius = 0.04
			cyl.height = 0.08
			col.shape = cyl
			col.position = Vector3(0.0, 0.04, 0.0)
			mi.node.add_child(col)

	var m0: Node3D = g_unit.models[0].node
	var m1: Node3D = g_unit.models[1].node

	# Advance to round 2 and run the host's real numbered round-2 Ambush arrival exchange.
	hmain.opr_army_manager.current_round = 2
	gmain.opr_army_manager.current_round = 2
	hnet.sent.clear()
	gnet.sent.clear()
	var arrivals_done := [false]
	var run_host_arrivals := func() -> void:
		await AmbushFacade.run_arrivals(hmain, 2)
		arrivals_done[0] = true
	run_host_arrivals.call()
	var prompt_deadline := Time.get_ticks_msec() + 5000
	while not Facade.deploy_panel_visible(gmain) and Time.get_ticks_msec() < prompt_deadline:
		await get_tree().process_frame
	await E2EBoot.settle(get_tree(), 3)
	assert_bool(Facade.deploy_panel_visible(gmain)).override_failure_message(
		"round-2 Ambush arrival prompt must open on the returning guest's table").is_true()
	assert_str(Facade.deploy_panel_text(gmain).to_lower()).contains("ambush")
	var req_msgs: Array = hnet.sent.filter(func(m: Dictionary) -> bool: return str(m.get("t", "")) == "request_ambush_turn")
	assert_int(req_msgs.size()).override_failure_message("host must send numbered request_ambush_turn").is_greater_equal(1)
	var ask_no := int((req_msgs[-1]["p"] as Dictionary).get("ask", 0))
	assert_int(ask_no).is_greater(0)
	assert_bool(SoloController.waits_off_table(g_unit)).is_true()

	var spot := Vector3(-0.30, 0.0, 0.25)
	assert_bool(await _drag_model_to(room, gmain, m0, spot)).is_true()
	await E2EBoot.settle(get_tree(), 4)
	assert_float(Vector2(m0.global_position.x - spot.x, m0.global_position.z - spot.z).length()).is_less(0.01)

	# Drop second model directly on top of the first during round-2 arrival: separation must push it
	# clear of the 32 mm base (no overlap) and keep it landed beside m0 (not returned to the tray).
	assert_bool(await _drag_model_to(room, gmain, m1, m0.global_position)).is_true()
	await E2EBoot.settle(get_tree(), 4)
	var sep := Vector2(m1.global_position.x - m0.global_position.x, m1.global_position.z - m0.global_position.z).length()
	var dist_spot := Vector2(m1.global_position.x - spot.x, m1.global_position.z - spot.z).length()
	assert_float(dist_spot).override_failure_message(
		"second arriving model must land on the board beside m0 (< 60 mm from spot), got %.4f m" % dist_spot).is_less(0.06)
	assert_float(m1.global_position.distance_to(t1)).override_failure_message(
		"second arriving model must not return to the tray").is_greater(0.20)
	assert_float(sep).override_failure_message(
		"second arriving model dropped on the first must clear both 32 mm bases (>= 31.9 mm apart), got %.4f m" % sep).is_greater_equal(0.0319)

	# Confirm the round-2 arrival prompt: guest answers with the same ask number, host accepts via
	# _take_ambush_answer -> _ambush_arrives, and both flags clear on host and guest.
	Facade.deploy_panel_btn1(gmain).pressed.emit()
	var arr_deadline := Time.get_ticks_msec() + 5000
	while not arrivals_done[0] and Time.get_ticks_msec() < arr_deadline:
		await get_tree().process_frame
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(arrivals_done[0]).override_failure_message("host round-2 arrival exchange must finish").is_true()
	var ans_msgs: Array = gnet.sent.filter(func(m: Dictionary) -> bool: return str(m.get("t", "")) == "ambush_turn_done")
	assert_int(ans_msgs.size()).is_equal(1)
	assert_int(int((ans_msgs[0]["p"] as Dictionary).get("ask", 0))).is_equal(ask_no)
	assert_bool(((ans_msgs[0]["p"] as Dictionary).get("units", []) as Array).has("u_arr_amb")).is_true()
	assert_bool(SoloController.unit_in_reserve(g_unit)).is_false()
	assert_bool(SoloController.waits_off_table(g_unit)).is_false()
	assert_int(int(g_unit.unit_properties.get("ambush_arrived_round", 0))).is_equal(2)
	assert_bool(SoloController.unit_in_reserve(u_arr["h"])).is_false()
	assert_bool(SoloController.waits_off_table(u_arr["h"])).is_false()
	assert_int(int(u_arr["h"].unit_properties.get("ambush_arrived_round", 0))).is_equal(2)


func test_offline_load_of_open_deployment_clears_waits_off_table_and_online_keeps_it() -> void:
	# 1. Online co-op deployment: partner leaves past grace; host presses Done while ordinary units
	# still sit on trays, so partner's non-Scout Ambush squad gets waits_off_table while deployment
	# stays open. Save the real file.
	var room := await _boot_room(true)
	var hmain: Node = room["hmain"]
	var hnet: WiredNet = room["hnet"]
	var gnet: WiredNet = room["gnet"]
	_mirror_unit(room, 1, "u_r14_h_ord", "HostOrdR14", Vector3(-0.20, 0.0, 0.90))
	var u_h_amb := _mirror_unit(room, 1, "u_r14_h_amb", "HostOwnAmbushR14", Vector3(-0.40, 0.0, 0.90), ["Ambush"])
	_mirror_unit(room, 2, "u_r14_p_ord", "PartnerOrdR14", Vector3(0.05, 0.0, 0.90))
	var u_p_amb := _mirror_unit(room, 2, "u_r14_p_amb", "PartnerAmbushR14", Vector3(0.30, 0.0, 0.90), ["Ambush"], [Vector3(0.40, 0.0, 0.90)])
	_mirror_unit(room, 3, "u_r14_ai1", "NachtOneR14", Vector3(-0.15, 0.0, -0.90))
	_mirror_unit(room, 3, "u_r14_ai2", "NachtTwoR14", Vector3(0.15, 0.0, -0.90))

	await Facade.deploy_begin_side(hmain, "neg_z", false)
	Facade.set_human_deploy(hmain)
	assert_int(SoloHarness.controller(hmain).deploy_pending()).is_greater_equal(1)

	gnet.connected = false
	Facade.disconnect_with_short_grace(hnet, 42, 2, 0.50)
	await _wait_grace_timeout(hnet, 2, 3000)

	Facade.deploy_panel_btn2(hmain).pressed.emit()
	await E2EBoot.settle(get_tree(), 6)
	assert_int(hmain.opr_army_manager.game_phase).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")
	assert_bool(SoloController.waits_off_table(u_p_amb["h"])).is_true()
	assert_bool(SoloController.unit_in_reserve(u_p_amb["h"])).is_true()
	assert_bool(SoloController.unit_in_reserve(u_h_amb["h"])).is_true()
	assert_bool(SoloController.waits_off_table(u_h_amb["h"])).is_false()

	var save_path := "user://coop_510_r14_open_deploy.nml"
	assert_int(hmain.save_manager.save_game(save_path)).is_equal(OK)

	# 2. Same file opened as an online host with the partner still missing: the mark stays.
	assert_int(await hmain.save_manager.load_game(save_path)).is_equal(OK)
	await E2EBoot.settle(get_tree(), 6)
	assert_str(str(Facade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")
	var online_p_amb: GameUnit = hmain.opr_army_manager.get_game_unit_by_id("u_r14_p_amb")
	var online_h_amb: GameUnit = hmain.opr_army_manager.get_game_unit_by_id("u_r14_h_amb")
	assert_object(online_p_amb).is_not_null()
	assert_bool(SoloController.waits_off_table(online_p_amb)).override_failure_message(
		"online host reload with partner still missing must keep waits_off_table").is_true()
	assert_bool(SoloController.unit_in_reserve(online_p_amb)).is_true()
	assert_bool(SoloController.waits_off_table(online_h_amb)).is_false()

	# 3. Same file reopened OFFLINE with the same computer army: mark clears, moving ONLY the
	# partner's Ambush squad onto the table and pressing Unit placed counts it and puts it in play,
	# while the host's own Ambush squad left on the tray stays in reserve.
	var orun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var omain: Node = orun.scene()
	await orun.simulate_frames(4)
	SoloHarness.fast(omain)
	SoloHarness.auto_saves(omain)
	SoloHarness.lesson_paused(omain)
	assert_int(await omain.save_manager.load_game(save_path)).is_equal(OK)
	await E2EBoot.settle(get_tree(), 6)
	Facade.set_human_deploy(omain)
	assert_str(str(Facade.deploy_fsm(omain).get("phase", ""))).is_equal("main")
	assert_int(SoloHarness.controller(omain).deploy_pending()).is_greater_equal(1)

	var off_p_amb: GameUnit = omain.opr_army_manager.get_game_unit_by_id("u_r14_p_amb")
	var off_h_amb: GameUnit = omain.opr_army_manager.get_game_unit_by_id("u_r14_h_amb")
	var off_h_ord: GameUnit = omain.opr_army_manager.get_game_unit_by_id("u_r14_h_ord")
	var off_p_ord: GameUnit = omain.opr_army_manager.get_game_unit_by_id("u_r14_p_ord")
	assert_object(off_p_amb).is_not_null()
	assert_bool(SoloController.waits_off_table(off_p_amb)).override_failure_message(
		"offline load of open deployment must clear waits_off_table").is_false()

	# Move just the whole partner Ambush squad into a legal spot and press real "Unit placed".
	off_p_amb.models[0].node.global_position = Vector3(-0.30, 0.0, 0.45)
	off_p_amb.models[1].node.global_position = Vector3(-0.24, 0.0, 0.45)
	Facade.clear_toast(omain)
	Facade.deploy_panel_btn1(omain).pressed.emit()
	await E2EBoot.settle(get_tree(), 6)
	assert_str(Facade.toast_text(omain)).override_failure_message(
		"Unit placed offline must accept the partner's Ambush squad, got toast '%s'" % Facade.toast_text(omain)).is_empty()
	assert_bool((Facade.deploy_fsm(omain).get("human_placed", {}) as Dictionary).has("u_r14_p_amb")).override_failure_message(
		"Unit placed offline must record partner's Ambush squad in human_placed").is_true()
	assert_bool(SoloController.unit_in_reserve(off_p_amb)).override_failure_message(
		"deployed partner Ambush squad must leave reserve on Unit placed").is_false()

	# Place the remaining ordinary units, leave HostOwnAmbushR14 on its tray, and finish deployment.
	off_h_ord.models[0].node.global_position = Vector3(-0.05, 0.0, 0.45)
	off_p_ord.models[0].node.global_position = Vector3(0.15, 0.0, 0.45)
	Facade.deploy_panel_btn2(omain).pressed.emit()
	await E2EBoot.settle(get_tree(), 8)
	assert_int(omain.opr_army_manager.game_phase).override_failure_message(
		"offline deployment must finish into PLAYING").is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(SoloController.unit_in_reserve(off_p_amb)).is_false()
	assert_bool(SoloController.waits_off_table(off_p_amb)).is_false()
	assert_bool(SoloController.off_field(off_p_amb)).override_failure_message(
		"deployed partner Ambush squad must be in play at battle start").is_false()
	assert_bool(SoloController.unit_in_reserve(off_h_amb)).override_failure_message(
		"own player's Ambush unit left on the tray must stay in reserve after offline load").is_true()
	assert_bool(SoloController.waits_off_table(off_h_amb)).is_false()
	CoreActivation.reset_all(omain)
