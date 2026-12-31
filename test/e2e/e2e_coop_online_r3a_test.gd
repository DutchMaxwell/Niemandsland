extends GdUnitTestSuite
## E2E — Online co-op R3a (host roll-off, Ambush/Scout notices, and read-only partner deployment view)
## across TWO connected live main.tscn tables.
## Proves:
## 1. Top-bar Roll-Off button is locked/hidden in online co-op (and press_roll_off sends nothing),
##    while staying visible and enabled in a two-human control room.
## 2. Host deployment setup delivers Ambush reserve and Scout set-aside log notices and a read-only
##    stage/turn panel (no action buttons) to the partner; advancing through Scout stage delivers
##    the Scout log notice and updates the partner panel; reaching done closes the partner panel.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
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

	func _object_manager() -> Node:
		return owner_main.object_manager if owner_main != null else null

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

	func rotate_objects_batch_networked(_batch: Array, _preview := false) -> void:
		pass

	func set_local_ready(_ready: bool) -> void:
		pass

	func is_local_ready() -> bool:
		return false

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
	SoloController.mission_reset("end", {})
	SoloController.mission_roles = {}
	SoloController.ai_deploy_edge = ""
	SoloController.deploy_sides = {}
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _boot_pair(coop: bool = true) -> Dictionary:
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
	hnet.my_slot = 1
	hnet.my_peer = 1
	hnet.owner_main = hmain
	hnet.connected_peers = [42]
	hnet.validated_peers = {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42}
	hnet.army_manager = hmain.opr_army_manager
	gnet.is_host = false
	gnet.my_slot = 2
	gnet.my_peer = 42
	gnet.owner_main = gmain
	gnet.peer_to_slot = {1: 1, 42: 2}
	gnet.slot_to_peer = {1: 1, 2: 42}
	gnet.army_manager = gmain.opr_army_manager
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
		m.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		if coop:
			m.solo_coop_table = true
			m.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
			for pid in [1, 2, 3]:
				var a := OPRApiClient.OPRArmy.new()
				a.name = "Army %d" % pid
				m.opr_army_manager.armies[pid] = a
			SoloHarness.start(m, [3], 1)
			m.solo_controller.network_manager = n
		else:
			m.solo_coop_table = false
			m.solo_ai_slots.clear()
			m.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
		Facade.set_fast_batch(m)
	_tables.append({"runner": hrun, "main": hmain, "net": hnet, "real_net": hreal})
	_tables.append({"runner": grun, "main": gmain, "net": gnet, "real_net": greal})
	return {"hmain": hmain, "gmain": gmain, "hnet": hnet, "gnet": gnet, "hrun": hrun, "grun": grun}


func _mirror_unit(pair: Dictionary, pid: int, uname: String, x_in: float, z_in: float,
		rules: Array = []) -> Dictionary:
	var uid := "r3a_%d_%s" % [pid, uname.to_snake_case()]
	var base_nid := _next_net_id
	_next_net_id += 4
	var created := {}
	for key in ["hmain", "gmain"]:
		var m: Node = pair[key]
		var spec := {
			"player": pid, "name": uname, "models": 2, "x_in": x_in, "z_step_in": 1.2,
			"quality": 3, "defense": 4, "tough": 1, "rules": rules,
			"game_system": "gf", "faction_folder": "battle_brothers",
		}
		var u: GameUnit = ParityTable._make_unit(m, spec, {})
		u.unit_properties["cost"] = 120
		m.opr_army_manager.game_units.erase(u.unit_id)
		u.unit_id = uid
		m.opr_army_manager.game_units[uid] = u
		for i in range(u.models.size()):
			var mi := u.models[i] as ModelInstance
			if mi != null and mi.node != null:
				mi.model_index = i
				mi.node.reparent(m.object_manager)
				mi.node.global_position.z += z_in * 0.0254
				mi.node.set_meta("network_id", base_nid + i)
		created[key] = u
	return {"id": uid, "h": created["hmain"] as GameUnit, "g": created["gmain"] as GameUnit}


func _move_unit_on_table(unit: GameUnit, net: WiredNet, x_m: float, z_m: float) -> void:
	var batch: Array = []
	for i in range(unit.models.size()):
		var mi := unit.models[i] as ModelInstance
		if mi == null or mi.node == null:
			continue
		var pos := Vector3(x_m + float(i) * 0.04, mi.node.global_position.y, z_m)
		mi.node.global_position = pos
		batch.append_array([int(mi.node.get_meta("network_id")), pos.x, pos.y, pos.z])
	net.broadcast_move_batch(batch)


func test_top_bar_roll_off_locked_in_online_coop_and_unlocked_in_two_human_control(timeout := 120000) -> void:
	var coop := await _boot_pair(true)
	var hmain: Node = coop["hmain"]
	var gmain: Node = coop["gmain"]
	var hnet: WiredNet = coop["hnet"]
	var gnet: WiredNet = coop["gnet"]
	var hrun: GdUnitSceneRunner = coop["hrun"]

	Facade.refresh_phase_ui(hmain)
	Facade.refresh_phase_ui(gmain)
	var hbtn: Button = Facade.roll_off_button(hmain)
	var gbtn: Button = Facade.roll_off_button(gmain)
	assert_bool(hbtn.visible).is_false()
	assert_bool(hbtn.disabled).is_true()
	assert_bool(gbtn.visible).is_false()
	assert_bool(gbtn.disabled).is_true()

	hnet.sent.clear()
	gnet.sent.clear()
	hmain.press_roll_off()
	gmain.press_roll_off()
	await hrun.simulate_frames(6)
	var roll_cmds := func(net: WiredNet) -> Array:
		return net.sent.filter(func(e: Dictionary) -> bool:
			return str(e.get("t", "")) in [DeploymentRollOff.CMD_REQUEST, DeploymentRollOff.CMD_DIE, DeploymentRollOff.CMD_RESULT])
	assert_bool(hmain.roll_off_result().is_empty()).is_true()
	assert_bool(roll_cmds.call(hnet).is_empty() and roll_cmds.call(gnet).is_empty()).is_true()

	var two := await _boot_pair(false)
	var thmain: Node = two["hmain"]
	var thnet: WiredNet = two["hnet"]
	Facade.refresh_phase_ui(thmain)
	var tbtn: Button = Facade.roll_off_button(thmain)
	assert_bool(tbtn.visible).is_true()
	assert_bool(tbtn.disabled).is_false()
	thnet.sent.clear()
	thmain.press_roll_off()
	await (two["hrun"] as GdUnitSceneRunner).simulate_frames(4)
	assert_bool(thnet.sent.is_empty()).is_false()


func test_partner_receives_notices_and_read_only_stage_panel_closing_on_done(timeout := 120000) -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var hrun: GdUnitSceneRunner = pair["hrun"]

	var u_p1 := _mirror_unit(pair, 1, "HostTrooper", 42.0, -6.0)
	_mirror_unit(pair, 2, "PartnerAmbush", 42.0, 0.0, ["Ambush"])
	var u_p2_scout := _mirror_unit(pair, 2, "PartnerScout", 42.0, 6.0, ["Scout"])
	_mirror_unit(pair, 3, "AiTrooper", -42.0, -4.0)

	Facade.clear_log(gmain)
	await Facade.deploy_begin_side(hmain, "neg_z", false)
	await hrun.simulate_frames(8)

	var glog := Facade.log_text(gmain)
	assert_bool(glog.contains("PartnerAmbush") and glog.contains("Ambush")).is_true()
	assert_bool(glog.contains("PartnerScout") and glog.contains("Scout phase later")).is_true()
	assert_bool(Facade.deploy_panel_visible(gmain)).is_true()
	if not Facade.deploy_panel_visible(gmain):
		return
	assert_bool(Facade.deploy_panel_text(gmain).contains("Your side's turn")).is_true()
	assert_bool(Facade.deploy_panel_btn1(gmain).visible).override_failure_message(
		"Connected partner strip shows its own action button 1 on its side's turn").is_true()
	assert_bool(Facade.deploy_panel_btn2(gmain).visible).override_failure_message(
		"Connected partner strip shows its own action button 2 on its side's turn").is_true()

	# Host places its unit; both human seats close main -> Scout stage notice & panel update ->
	# Partner places its Scout via its own strip -> both human seats close Scout -> done hides panel.
	_move_unit_on_table(u_p1["h"] as GameUnit, hnet, -0.3, 0.45)
	await hrun.simulate_frames(4)
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await hrun.simulate_frames(8)
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await hrun.simulate_frames(4)
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await hrun.simulate_frames(8)
	assert_bool(Facade.log_text(gmain).contains("SCOUT phase:")).is_true()
	assert_bool(Facade.deploy_panel_text(gmain).to_lower().contains("scout")).is_true()
	_move_unit_on_table(u_p2_scout["h"] as GameUnit, hnet, 0.3, 0.45)
	await hrun.simulate_frames(4)
	Facade.deploy_panel_btn1(gmain).pressed.emit()
	await hrun.simulate_frames(4)
	Facade.deploy_panel_btn1(hmain).pressed.emit()
	await hrun.simulate_frames(4)
	assert_str(Facade.close_seat(hmain, 2)).is_empty()
	await hrun.simulate_frames(8)
	assert_str(str(Facade.deploy_fsm(gmain).get("phase", ""))).is_equal("done")
	assert_bool(Facade.deploy_panel_visible(gmain)).is_false()
