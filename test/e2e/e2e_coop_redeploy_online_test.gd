extends GdUnitTestSuite
## E2E — online co-op, the host's Re-Deployment question: while it is open only the seat asked moves, and only the unit
## in its hand (drag, R, Shift+R). Two real tables on one wire; the question travels in the host's room state.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const Setup := preload("res://test/support/redeploy_facade.gd")
const NetworkManager := preload("res://scripts/network_manager.gd")
const ObjectManagerScript := preload("res://scripts/object_manager.gd")


class WiredNet extends NetworkManager:
	var my_peer := 1
	var my_slot := 1
	var _remote_sender := 0
	var peers_by_id: Dictionary = {}
	var sent: Array = []
	var connected := true
	var accepted_moves := 0   # move and turn batches this table sent as done, not as a hand still moving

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
		if method.ends_with("_objects_batch_networked") and args.size() == 1:
			accepted_moves += 1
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
				var prev := dst._remote_sender
				dst._remote_sender = my_peer
				dst._on_raw_command(my_peer, frame)
				dst._remote_sender = prev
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
var _next_nid := 8800


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_tables.clear()
	_next_nid = 8800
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


func _boot_room() -> Dictionary:
	var hrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var hmain: Node = hrun.scene()
	var grun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var gmain: Node = grun.scene()
	await hrun.simulate_frames(4)
	await grun.simulate_frames(4)

	var hreal: Node = hmain.network_manager
	var greal: Node = gmain.network_manager
	var hnet := WiredNet.new()
	var gnet := WiredNet.new()
	hmain.add_child(hnet)
	gmain.add_child(gnet)
	hnet.is_host = true
	hnet.my_peer = 1
	hnet.my_slot = 1
	hnet.connected_peers.assign([42])
	hnet.validated_peers = {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42}
	hnet.token_to_slot = {"tok_host": 1, "tok_redeploy_p2": 2}
	hnet.table_number.open_room()
	gnet.is_host = false
	gnet.my_peer = 42
	gnet.my_slot = 2
	gnet.peer_to_slot = hnet.peer_to_slot.duplicate()
	gnet.slot_to_peer = hnet.slot_to_peer.duplicate()
	gnet.table_number.take_over(hnet.table_number.wire())
	var peers := {1: hnet, 42: gnet}
	hnet.peers_by_id = peers
	gnet.peers_by_id = peers

	Facade.swap_net(hmain, hnet)
	Facade.swap_net(gmain, gnet)
	var mains: Array = [hmain, gmain]
	for main: Node in mains:
		main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		main.opr_army_manager.current_round = 1
		main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		main.solo_ai_slots = {3: true}
		main.solo_coop_table = true
		var pivot := main.get_node_or_null("CameraPivot")
		if pivot != null:
			pivot.set_process(false)
		SoloHarness.fast(main)
		SoloHarness.auto_saves(main)
		SoloHarness.lesson_paused(main)
	SoloHarness.start(hmain, [3], 1)
	hmain.solo_coop_table = true

	_tables.append({"main": hmain, "net": hnet, "real_net": hreal})
	_tables.append({"main": gmain, "net": gnet, "real_net": greal})
	return {"hmain": hmain, "gmain": gmain, "hnet": hnet, "gnet": gnet, "mains": mains}


func _make_clickable_unit(main: Node, pid: int, uid: String, uname: String, pos: Vector3, nid: int,
		rules: Array = [], system := "gff", extra_positions: Array = []) -> GameUnit:
	var gu := GameUnit.new()
	gu.unit_id = uid
	var faction := "eternal_wardens" if system == "aofr" else "battle_brothers"
	gu.unit_properties = {
		"unit_id": uid, "name": uname, "player_id": pid, "game_system": system,
		"faction_folder": faction, "special_rules": rules.duplicate(), "base_size_round": 32,
	}
	var positions: Array = [pos]
	positions.append_array(extra_positions)
	for i in positions.size():
		var p: Vector3 = positions[i]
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
		rules: Array = [], system := "gff", extra_positions: Array = []) -> Dictionary:
	var nid := _next_nid + 1
	_next_nid += 1 + extra_positions.size()
	return {
		"nid": nid,
		"h": _make_clickable_unit(room["hmain"], pid, uid, uname, pos, nid, rules, system, extra_positions),
		"g": _make_clickable_unit(room["gmain"], pid, uid, uname, pos, nid, rules, system, extra_positions),
	}


func _mirror_regiment(room: Dictionary, pid: int, uid: String, uname: String, pos: Vector3,
		rules: Array = []) -> Dictionary:
	var u := _mirror_unit(room, pid, uid, uname, pos, rules, "aofr")
	_next_nid += 1
	var trays := {}
	for k in ["h", "g"]:
		var main: Node = room[k + "main"]
		var gu: GameUnit = u[k]
		gu.unit_properties.merge({"regiment_mode": true, "base_size_round": 25, "base_width_mm": 25, "base_depth_mm": 25}, true)
		var tray: RegimentTray = main.opr_army_manager.form_regiment(gu).tray
		tray.set_meta("network_id", _next_nid)
		tray.global_position = pos
		trays[k] = tray
	u["trays"] = trays
	return u


func _drag_node(room: Dictionary, acting: Node, node: Node3D, target_world: Vector3,
		keep_selection := false) -> void:
	var mid := (node.global_position + target_world) * 0.5
	var cam := Facade.focus_table_for_input(acting, room["mains"], mid)
	await E2EBoot.settle(get_tree(), 2)
	var vp := acting.get_viewport()
	var p0 := cam.unproject_position(node.global_position + Vector3(0.0, 0.04, 0.0))
	var p1 := cam.unproject_position(target_world)
	if not keep_selection:
		Setup.select_objects(acting, [])
	E2EBoot.click_canvas(vp, p0, true)
	await E2EBoot.settle(get_tree(), 2)
	var p_mid := p0.lerp(p1, 0.45)
	E2EBoot.motion_canvas(vp, p_mid, p_mid - p0, MOUSE_BUTTON_MASK_LEFT)
	await E2EBoot.settle(get_tree(), 2)
	E2EBoot.motion_canvas(vp, p1, p1 - p_mid, MOUSE_BUTTON_MASK_LEFT)
	await E2EBoot.settle(get_tree(), 3)
	E2EBoot.click_canvas(vp, p1, false)
	await E2EBoot.settle(get_tree(), 4)


func _turn_node_with_r(room: Dictionary, acting: Node, node: Node3D, aim_world: Vector3) -> void:
	var cam := Facade.focus_table_for_input(acting, room["mains"], node.global_position)
	await E2EBoot.settle(get_tree(), 2)
	var vp := acting.get_viewport()
	var p_aim := cam.unproject_position(aim_world)
	E2EBoot.motion_canvas(vp, p_aim, Vector2.ZERO, 0)
	Setup.select_objects(acting, [node])
	var r_down := InputEventKey.new()
	r_down.keycode = KEY_R
	r_down.physical_keycode = KEY_R
	r_down.pressed = true
	vp.push_input(r_down)
	await E2EBoot.settle(get_tree(), 4)
	var r_up := InputEventKey.new()
	r_up.keycode = KEY_R
	r_up.physical_keycode = KEY_R
	r_up.pressed = false
	vp.push_input(r_up)
	await E2EBoot.settle(get_tree(), 4)


const EPS := Vector3(0.02, 0.05, 0.02)


## The host's question to player 1, with `hand` ({} = none yet) in the hand at its place now.
func _question(hand: GameUnit = null) -> Dictionary:
	var start := {}
	if hand != null:
		for m: ModelInstance in hand.models:
			var n: Node3D = m.node
			start[str(int(n.get_meta("network_id")))] = [n.global_position.x, n.global_position.y, n.global_position.z, n.rotation.y]
	return {"seat": 1, "ask": 1, "unit": "" if hand == null else hand.unit_id, "start": start, "passed": [], "last": 0}


func _node(pair: Dictionary, side := "h") -> Node3D:
	return (pair[side] as GameUnit).models[0].node


func test_only_the_unit_in_hand_moves_or_turns_while_the_question_is_open(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var a := _mirror_unit(room, 1, "u_a", "HostAlpha", Vector3(-0.45, 0.0, -0.45), ["Re-Deployment"])
	var b := _mirror_unit(room, 1, "u_b", "HostBeta", Vector3(-0.15, 0.0, -0.45))
	_mirror_unit(room, 2, "u_p", "PartnerGuard", Vector3(0.35, 0.0, -0.45))
	await E2EBoot.settle(get_tree(), 4)
	Setup.restore_question(hmain, _question(a["h"]))

	var a_at := _node(a).global_position
	Setup.select_objects(hmain, [_node(a), _node(b)])
	await _drag_node(room, hmain, _node(a), Vector3(-0.45, 0.0, -0.30), true)
	assert_vector(_node(a).global_position).override_failure_message("two units never move together").is_equal_approx(a_at, EPS)
	assert_str(Setup.last_toast(hmain)).is_equal("Re-Deployment: move only one unit at a time.")

	var b_turn := _node(b).rotation.y
	await _turn_node_with_r(room, hmain, _node(b), Vector3(-0.15, 0.0, 0.10))
	assert_float(_node(b).rotation.y).override_failure_message("R turns no second unit").is_equal_approx(b_turn, 0.01)
	Setup.select_objects(hmain, [_node(b)])
	hmain.object_manager.rotate_selected_group(45.0)
	assert_float(_node(b).rotation.y).override_failure_message("Shift+R turns no second unit").is_equal_approx(b_turn, 0.01)

	var a_turn := _node(a).rotation.y
	await _turn_node_with_r(room, hmain, _node(a), Vector3(-0.45, 0.0, 0.10))
	assert_float(absf(angle_difference(_node(a).rotation.y, a_turn))).override_failure_message("R turns the unit in hand").is_greater(0.1)
	await _drag_node(room, hmain, _node(a), Vector3(-0.45, 0.0, -0.30))
	assert_float(_node(a).global_position.z).override_failure_message("the unit in hand moves").is_greater(a_at.z + 0.1)


func test_the_partner_waits_while_the_room_state_carries_the_hosts_question(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var p := _mirror_unit(room, 2, "u_p", "PartnerGuard", Vector3(0.35, 0.0, -0.45))
	await E2EBoot.settle(get_tree(), 4)
	Setup.restore_question(hmain, _question())
	Setup.broadcast_room(hmain)
	await E2EBoot.settle(get_tree(), 4)
	var at := _node(p, "g").global_position
	await _drag_node(room, gmain, _node(p, "g"), Vector3(0.35, 0.0, -0.30))
	assert_vector(_node(p, "g").global_position).is_equal_approx(at, EPS)
	assert_str(Setup.last_toast(gmain)).is_equal("Re-Deployment: waiting for P1.")
	Setup.deliver_room_without_question(hmain, gmain)
	assert_dict(Setup.coop_redeploy_state(gmain)).override_failure_message("a state without the question ends it").is_empty()

	Setup.restore_question(hmain, {})
	assert_dict(Setup.coop_redeploy_state(hmain)).override_failure_message("no question stays no question").is_empty()
	Setup.broadcast_room(hmain)
	await E2EBoot.settle(get_tree(), 4)
	await _drag_node(room, gmain, _node(p, "g"), Vector3(0.35, 0.0, -0.30))
	assert_float(_node(p, "g").global_position.z).override_failure_message("free again").is_greater(at.z + 0.1)


func test_a_unit_already_in_the_partners_hand_goes_back_when_the_question_arrives(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var p := _mirror_unit(room, 2, "u_p", "PartnerGuard", Vector3(0.35, 0.0, -0.45))
	await E2EBoot.settle(get_tree(), 4)
	var node := _node(p, "g")
	var at := node.global_position
	var turn := node.rotation.y
	var to := Vector3(0.35, 0.0, -0.20)
	var cam := Facade.focus_table_for_input(gmain, room["mains"], (at + to) * 0.5)
	await E2EBoot.settle(get_tree(), 2)
	var vp := gmain.get_viewport()
	var p0 := cam.unproject_position(at + Vector3(0.0, 0.04, 0.0))
	var p1 := cam.unproject_position(to)
	Setup.select_objects(gmain, [])
	E2EBoot.click_canvas(vp, p0, true)
	await E2EBoot.settle(get_tree(), 2)
	E2EBoot.motion_canvas(vp, p0.lerp(p1, 0.6), p0.lerp(p1, 0.6) - p0, MOUSE_BUTTON_MASK_LEFT)
	await E2EBoot.settle(get_tree(), 4)
	assert_float(node.global_position.z).override_failure_message("fixture: the partner is not dragging").is_greater(at.z + 0.05)
	var r := InputEventKey.new()
	r.keycode = KEY_R
	r.physical_keycode = KEY_R
	r.pressed = true
	vp.push_input(r)
	await E2EBoot.settle(get_tree(), 4)
	assert_float(_node(p).global_position.z).override_failure_message("fixture: the host sees the drag").is_greater(at.z + 0.05)
	var moves: int = gmain.network_manager.accepted_moves

	Setup.restore_question(hmain, _question())
	Setup.broadcast_room(hmain)
	await E2EBoot.settle(get_tree(), 4)
	E2EBoot.motion_canvas(vp, p1, p1 - p0.lerp(p1, 0.6), MOUSE_BUTTON_MASK_LEFT)
	await E2EBoot.settle(get_tree(), 2)
	r = r.duplicate()
	r.pressed = false
	vp.push_input(r)
	E2EBoot.click_canvas(vp, p1, false)
	await E2EBoot.settle(get_tree(), 4)
	assert_vector(node.global_position).override_failure_message("the guest's table").is_equal_approx(at, EPS)
	assert_float(absf(angle_difference(node.rotation.y, turn))).override_failure_message("the guest's facing").is_less(0.05)
	assert_int(gmain.network_manager.accepted_moves).override_failure_message("no move was sent").is_equal(moves)
	await get_tree().create_timer(ObjectManagerScript.PREVIEW_LEASE_S + 1.0).timeout   # the host's preview of the drag runs out
	assert_vector(_node(p).global_position).override_failure_message("the host's table").is_equal_approx(at, EPS)


func test_a_start_that_does_not_fit_the_unit_empties_the_hand(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var a := _mirror_unit(room, 1, "u_a", "HostAlpha", Vector3(-0.45, 0.0, -0.45), ["Re-Deployment"])
	var damaged := _question(a["h"])
	damaged["start"] = {}
	Setup.restore_question(hmain, damaged)
	assert_str(str(Setup.coop_redeploy_state(hmain).get("unit", "?"))).is_empty()


func test_the_unit_in_hand_may_be_picked_up_again_from_beside_the_table(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var a := _mirror_unit(room, 1, "u_a", "HostAlpha", Vector3(-0.45, 0.0, -0.45), ["Re-Deployment"])
	await E2EBoot.settle(get_tree(), 4)
	Setup.restore_question(hmain, _question(a["h"]))
	_node(a).global_position = Vector3(-0.45, 0.0, -0.68)
	await E2EBoot.settle(get_tree(), 4)
	await _drag_node(room, hmain, _node(a), Vector3(-0.45, 0.0, -0.45))
	assert_float(_node(a).global_position.z).override_failure_message(Setup.last_toast(hmain)).is_greater(-0.6)


## The partner sits on the host's side: their deployment is judged against that side's edge, not the computer's.
func test_the_partners_zone_is_the_zone_of_their_side(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var near := _mirror_unit(room, 2, "u_near", "PartnerNear", Vector3(0.35, 0.0, -0.45))
	var far := _mirror_unit(room, 2, "u_far", "PartnerFar", Vector3(0.35, 0.0, 0.45))
	await E2EBoot.settle(get_tree(), 4)
	assert_str(hmain.table_deploy_break(near["h"])).is_empty()
	assert_str(hmain.table_deploy_break(far["h"])).is_not_empty()


func _plain_click(room: Dictionary, acting: Node, node: Node3D) -> void:
	var cam := Facade.focus_table_for_input(acting, room["mains"], node.global_position)
	await E2EBoot.settle(get_tree(), 2)
	var at := cam.unproject_position(node.global_position + Vector3(0.0, 0.04, 0.0))
	Setup.select_objects(acting, [])
	E2EBoot.click_canvas(acting.get_viewport(), at, true)
	await E2EBoot.settle(get_tree(), 2)
	E2EBoot.click_canvas(acting.get_viewport(), at, false)
	await E2EBoot.settle(get_tree(), 2)


func _hand(main: Node) -> String:
	return str(Setup.coop_redeploy_state(main).get("unit", ""))


## The host's table in the step, its question to player 1 still without a unit.
func _open_question(room: Dictionary) -> void:
	Setup.roll_off(room["hmain"], {"winner_is_ai": false, "phase": "redeploy", "human_turn": false, "human_out": true})
	Setup.restore_question(room["hmain"], _question())
	Setup.broadcast_room(room["hmain"])
	await E2EBoot.settle(get_tree(), 4)


func test_a_plain_click_chooses_nothing_and_a_drag_chooses_the_unit(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var a := _mirror_unit(room, 1, "u_a", "HostAlpha", Vector3(-0.45, 0.0, -0.45), ["Re-Deployment"])
	await _open_question(room)
	var at := _node(a).global_position
	await _plain_click(room, hmain, _node(a))
	assert_str(_hand(hmain)).is_empty()
	await _drag_node(room, hmain, _node(a), Vector3(-0.45, 0.0, -0.30))
	assert_float(_node(a).global_position.z).override_failure_message("the first drag moves the unit").is_greater(at.z + 0.1)
	assert_str(_hand(hmain)).is_equal("u_a")
	var start: Array = (Setup.coop_redeploy_state(hmain)["start"] as Dictionary).values()[0]
	assert_vector(Vector3(start[0], start[1], start[2])).override_failure_message("where it stood before").is_equal_approx(at, EPS)
	assert_str(_hand(room["gmain"])).is_equal("u_a")
	assert_str(Setup.deploy_strip_text(hmain)).contains("HostAlpha is chosen")


func test_choosing_another_unit_puts_the_first_back_on_both_tables(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var a := _mirror_unit(room, 1, "u_a", "HostAlpha", Vector3(-0.45, 0.0, -0.45), ["Re-Deployment"])
	var b := _mirror_unit(room, 1, "u_b", "HostBeta", Vector3(-0.15, 0.0, -0.45))
	await _open_question(room)
	var at := _node(a).global_position
	var turn := _node(a).rotation.y
	await _drag_node(room, hmain, _node(a), Vector3(-0.45, 0.0, -0.30))
	await _turn_node_with_r(room, hmain, _node(a), Vector3(-0.45, 0.0, 0.10))
	await _drag_node(room, hmain, _node(b), Vector3(0.05, 0.0, -0.45))
	assert_str(_hand(hmain)).is_equal("u_b")
	for side: String in ["h", "g"]:
		assert_vector(_node(a, side).global_position).override_failure_message(side).is_equal_approx(at, EPS)
		assert_float(absf(angle_difference(_node(a, side).rotation.y, turn))).override_failure_message(side).is_less(0.05)


func test_choosing_a_second_unit_puts_a_block_back_on_both_tables(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var block := _mirror_regiment(room, 1, "u_blk", "HostBlock", Vector3(-0.45, 0.0, -0.45), ["Re-Deployment"])
	var b := _mirror_unit(room, 1, "u_b", "HostBeta", Vector3(-0.15, 0.0, -0.45), [], "aofr")
	await _open_question(room)
	var tray: Node3D = block["trays"]["h"]
	var at := tray.global_position
	await _drag_node(room, hmain, tray, Vector3(-0.45, 0.0, -0.25))
	assert_str(_hand(hmain)).is_equal("u_blk")
	assert_float(tray.global_position.z).override_failure_message("the block moves").is_greater(at.z + 0.1)
	await _drag_node(room, hmain, _node(b), Vector3(0.05, 0.0, -0.45))
	for side: String in ["h", "g"]:
		assert_vector((block["trays"][side] as Node3D).global_position).override_failure_message(side).is_equal_approx(at, EPS)


func test_a_saved_table_resumes_the_question_with_the_unit_in_hand(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var a := _mirror_unit(room, 1, "u_a", "HostAlpha", Vector3(-0.45, 0.0, -0.45), ["Re-Deployment"])
	await _open_question(room)
	await _drag_node(room, hmain, _node(a), Vector3(-0.45, 0.0, -0.30))
	var saved: Variant = JSON.parse_string(JSON.stringify(Setup.capture_checkpoint(hmain)))
	Setup.restore_question(hmain, {})
	Setup.restore_checkpoint(hmain, saved)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(Setup.checkpoint_lost(hmain)).is_false()
	assert_str(_hand(hmain)).is_equal("u_a")
	assert_str(Setup.deploy_strip_text(hmain)).contains("HostAlpha is chosen")

	var damaged: Dictionary = JSON.parse_string(JSON.stringify(saved))
	damaged["redeploy_coop"]["start"] = {}
	var stands := _node(a).global_position
	Setup.restore_checkpoint(hmain, damaged)
	await E2EBoot.settle(get_tree(), 4)
	assert_str(_hand(hmain)).override_failure_message("a start that fits nothing is none").is_empty()
	assert_vector(_node(a).global_position).is_equal_approx(stands, EPS)


func test_a_table_without_a_question_survives_two_loads(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	_mirror_unit(room, 1, "u_a", "HostAlpha", Vector3(-0.45, 0.0, -0.45), ["Re-Deployment"])
	Setup.roll_off(hmain, {"winner_is_ai": false, "phase": "main", "human_turn": false, "human_out": true})
	for _i in 2:
		var saved: Variant = JSON.parse_string(JSON.stringify(Setup.capture_checkpoint(hmain)))
		hmain.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		Setup.restore_checkpoint(hmain, saved)
		await E2EBoot.settle(get_tree(), 4)
		assert_bool(Setup.checkpoint_lost(hmain)).is_false()


func _count_log(main: Node, needle: String) -> int:
	return main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains(needle)).size()


func _playing(main: Node) -> bool:
	return int(main.opr_army_manager.game_phase) == int(OPRArmyManager.GamePhase.PLAYING)


## A unit with Vanguard on both tables, its origin as its deployment wrote it.
func _vanguard_unit(room: Dictionary, uid: String, uname: String, pos: Vector3) -> Dictionary:
	var u := _mirror_unit(room, 1, uid, uname, pos, ["Re-Deployment", "Vanguard"])
	for side: String in ["h", "g"]:
		(u[side] as GameUnit).unit_properties["faction_folder"] = "dark_brothers"
		(u[side] as GameUnit).unit_properties["vanguard_from"] = [[pos.x, pos.z]]
	return u


func _assert_origin(u: Dictionary, at: Vector3, why: String) -> void:
	for side: String in ["h", "g"]:
		var from: Array = (u[side] as GameUnit).unit_properties.get("vanguard_from", [])
		assert_int(from.size()).override_failure_message("%s %s" % [why, side]).is_equal(1)
		if from.size() == 1:
			assert_vector(Vector2(from[0][0], from[0][1])).override_failure_message("%s %s" % [why, side]) \
				.is_equal_approx(Vector2(at.x, at.z), Vector2(0.002, 0.002))


func test_choosing_another_unit_gives_the_first_its_vanguard_origin_back(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var a := _vanguard_unit(room, "u_a", "HostAlpha", Vector3(-0.45, 0.0, -0.45))
	var b := _mirror_unit(room, 1, "u_b", "HostBeta", Vector3(-0.15, 0.0, -0.45))
	await _open_question(room)
	var at := _node(a).global_position
	await _drag_node(room, hmain, _node(a), Vector3(-0.25, 0.0, -0.45))
	assert_float((a["h"] as GameUnit).unit_properties["vanguard_from"][0][0]) \
		.override_failure_message("fixture: the drop wrote a new origin").is_greater(at.x + 0.1)
	var saved: Variant = JSON.parse_string(JSON.stringify(Setup.capture_checkpoint(hmain)))
	Setup.restore_checkpoint(hmain, saved)
	await E2EBoot.settle(get_tree(), 4)
	await _drag_node(room, hmain, _node(b), Vector3(0.05, 0.0, -0.45))
	_assert_origin(a, at, "the origin of the place it went back to")


func test_a_table_loaded_without_its_room_puts_the_unit_back_and_asks_the_solo_way(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var a := _mirror_unit(room, 1, "u_a", "HostAlpha", Vector3(-0.45, 0.0, -0.45), ["Re-Deployment"])
	var b := _mirror_unit(room, 1, "u_b", "HostBeta", Vector3(-0.15, 0.0, -0.45))
	_mirror_unit(room, 3, "u_ai", "NachtOne", Vector3(0.55, 0.0, 0.45))
	await _open_question(room)
	var at := _node(a).global_position
	await _drag_node(room, hmain, _node(a), Vector3(-0.45, 0.0, -0.30))
	var saved: Variant = JSON.parse_string(JSON.stringify(Setup.capture_checkpoint(hmain)))
	var cards: Array = []
	hmain.child_entered_tree.connect(func(n: Node) -> void:
		if n is PromptCard and (n as PromptCard).title == "Re-Deployment":
			cards.append(n))
	hmain.network_manager.connected = false
	hmain.network_manager.table_number.leave_room()   # as a disconnect does: this table belongs to no room
	Setup.restore_checkpoint(hmain, saved)
	await E2EBoot.settle(get_tree(), 8)
	assert_bool(Setup.checkpoint_lost(hmain)).is_false()
	assert_dict(Setup.coop_redeploy_state(hmain)).is_empty()
	assert_vector(_node(a).global_position).override_failure_message("the unit in hand goes back").is_equal_approx(at, Vector3(0.02, 0.05, 0.02))
	assert_int(cards.size()).override_failure_message("the solo question, before anything else moves").is_equal(1)
	if cards.is_empty():
		return
	(cards[0] as PromptCard).resolve(true)
	await E2EBoot.settle(get_tree(), 4)
	await _drag_node(room, hmain, _node(b), Vector3(0.05, 0.0, -0.45))
	Setup.press_start(hmain)
	await E2EBoot.settle(get_tree(), 8)
	assert_int(_count_log(hmain, "Re-Deployment: P1 removes HostBeta")).is_equal(1)
	assert_int(cards.size()).override_failure_message("the carrier's second turn is asked").is_equal(2)
	if cards.size() < 2:
		return
	(cards[1] as PromptCard).resolve(false)
	await E2EBoot.settle(get_tree(), 4)
	Setup.press_start(hmain)
	await E2EBoot.settle(get_tree(), 8)
	assert_bool(_playing(hmain)).override_failure_message("Start finishes the step: %s" % Setup.last_toast(hmain)).is_true()


func test_a_press_that_outlives_its_question_chooses_nothing(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var a := _mirror_unit(room, 1, "u_a", "HostAlpha", Vector3(-0.45, 0.0, -0.45), ["Re-Deployment"])
	await _open_question(room)
	var from := _node(a).global_position
	var to := Vector3(-0.45, 0.0, -0.30)
	var cam := Facade.focus_table_for_input(hmain, room["mains"], (from + to) * 0.5)
	await E2EBoot.settle(get_tree(), 2)
	var vp := hmain.get_viewport()
	var p0 := cam.unproject_position(from + Vector3(0.0, 0.04, 0.0))
	var p1 := cam.unproject_position(to)
	Setup.select_objects(hmain, [])
	E2EBoot.click_canvas(vp, p0, true)
	await E2EBoot.settle(get_tree(), 2)
	Setup.restore_question(hmain, {})
	E2EBoot.motion_canvas(vp, p1, p1 - p0, MOUSE_BUTTON_MASK_LEFT)
	await E2EBoot.settle(get_tree(), 3)
	E2EBoot.click_canvas(vp, p1, false)
	await E2EBoot.settle(get_tree(), 3)
	assert_dict(Setup.coop_redeploy_state(hmain)).override_failure_message("nothing is written into a closed question").is_empty()


func test_a_saved_phase_and_its_question_go_together(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	_mirror_unit(room, 1, "u_a", "HostAlpha", Vector3(-0.45, 0.0, -0.45), ["Re-Deployment"])
	await _open_question(room)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(Setup.capture_checkpoint(hmain)))
	var without: Dictionary = saved.duplicate(true)
	without.erase("redeploy_coop")
	var placing: Dictionary = saved.duplicate(true)
	placing["deploy_fsm"]["phase"] = "main"
	var nobody: Dictionary = saved.duplicate(true)
	nobody["redeploy_coop"]["seat"] = 0
	for broken: Dictionary in [without, placing, nobody]:
		Setup.restore_checkpoint(hmain, broken)
		await E2EBoot.settle(get_tree(), 4)
		assert_bool(Setup.checkpoint_lost(hmain)).override_failure_message(str(broken.get("redeploy_coop"))).is_true()
		Setup.restore_checkpoint(hmain, saved)
		await E2EBoot.settle(get_tree(), 4)
		assert_bool(Setup.checkpoint_lost(hmain)).override_failure_message("fixture: the sound file loads").is_false()


func test_a_unit_whose_old_place_is_taken_stays_and_no_other_is_chosen(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var a := _mirror_unit(room, 1, "u_a", "HostAlpha", Vector3(-0.45, 0.0, -0.45), ["Re-Deployment"])
	var b := _mirror_unit(room, 1, "u_b", "HostBeta", Vector3(-0.15, 0.0, -0.45))
	await _open_question(room)
	var at := _node(a).global_position
	await _drag_node(room, hmain, _node(a), Vector3(-0.45, 0.0, -0.15))
	var dropped := _node(a).global_position
	assert_float(dropped.distance_to(at)).override_failure_message("fixture: the unit moved").is_greater(0.2)
	var land: Node3D = hmain.terrain_overlay   # a wall moved onto the old place
	land.grid_cells[land.world_to_cell(at)] = land.TerrainType.CONTAINER
	var saved: Variant = JSON.parse_string(JSON.stringify(Setup.capture_checkpoint(hmain)))
	var second := _node(b).global_position
	await _drag_node(room, hmain, _node(b), Vector3(0.05, 0.0, -0.45))
	assert_vector(_node(a).global_position).override_failure_message("it stays where it was put down").is_equal_approx(dropped, Vector3(0.002, 0.002, 0.002))
	assert_vector(_node(b).global_position).override_failure_message("no other unit is chosen").is_equal_approx(second, Vector3(0.002, 0.002, 0.002))
	assert_str(_hand(hmain)).is_equal("u_a")
	assert_str(Setup.last_toast(hmain)).contains("HostAlpha cannot go back, its old place is taken. Press Ready or Pass.")

	hmain.network_manager.connected = false
	hmain.network_manager.table_number.leave_room()
	Setup.restore_checkpoint(hmain, saved)
	await E2EBoot.settle(get_tree(), 8)
	assert_dict(Setup.coop_redeploy_state(hmain)).is_empty()
	assert_vector(_node(a).global_position).override_failure_message("loaded alone, it stays too").is_equal_approx(dropped, Vector3(0.02, 0.05, 0.02))


func test_a_damaged_origin_or_a_foreign_unit_leaves_the_hand_empty(timeout := 120000) -> void:
	var room := await _boot_room()
	var hmain: Node = room["hmain"]
	var a := _mirror_unit(room, 1, "u_a", "HostAlpha", Vector3(-0.45, 0.0, -0.45), ["Re-Deployment"])
	var p := _mirror_unit(room, 2, "u_p", "PartnerGuard", Vector3(0.45, 0.0, -0.45))
	await _open_question(room)
	var sound := _question(a["h"])
	sound["from"] = [[-0.45, -0.45]]
	Setup.restore_question(hmain, sound)
	assert_str(_hand(hmain)).override_failure_message("fixture: a sound hand is kept").is_equal("u_a")
	for damaged: Variant in [[[]], 3, [[1.0, "x"]]]:
		var q := _question(a["h"])
		q["from"] = damaged
		Setup.restore_question(hmain, q)
		assert_str(_hand(hmain)).override_failure_message("origin %s" % str(damaged)).is_empty()
	Setup.restore_question(hmain, _question(p["h"]))
	assert_str(_hand(hmain)).override_failure_message("the partner's unit is not in player 1's hand").is_empty()
