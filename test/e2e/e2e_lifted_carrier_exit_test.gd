extends GdUnitTestSuite
## E2E — Two live main.tscn tables, Move All enabled: guest holds the host's living transport
## LIFTED (in Y and sideways) as an uncommitted drag preview while the host unloads cargo.
## Both a ranked AoF:R block and a loose unit must land at ground height beside the carrier's
## resting spot on both tables, and stay at ground height after the guest cancels or drops elsewhere.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const INCH := 0.0254
const LIFT_M := 0.05


class WiredNet extends "res://scripts/network_manager.gd":
	var peers_by_id: Dictionary = {}
	var my_peer: int = 1
	var my_slot: int = 1
	var _remote_sender: int = 0
	var connected: bool = true

	func is_multiplayer_active() -> bool:
		return connected

	func _is_session_host() -> bool:
		return is_host

	func _validate_rpc_ready(_context: String = "") -> bool:
		return connected

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func _get_sender() -> int:
		return _command_sender if _command_sender > 0 else _remote_sender

	func _object_manager() -> Node:
		return get_parent().get_node_or_null("ObjectManager") if get_parent() != null else null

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
			if is_instance_valid(raw) and (raw as WiredNet).connected:
				var dst := raw as WiredNet
				var prev := dst._remote_sender
				dst._remote_sender = my_peer
				dst.callv(method, args.duplicate(true))
				dst._remote_sender = prev

	func _remote_call_unreliable(method: String, args: Array = [], target_peer: int = 0) -> void:
		_remote_call(method, args, target_peer)


var _tables: Array = []
var _root_before: Array
var _epoch_before: int = 199


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_epoch_before = AiActRecorder.rules_epoch
	_root_before = E2EBoot.root_children(get_tree())
	_tables.clear()


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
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
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _boot_pair() -> Dictionary:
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

	Facade.swap_net(hmain, hnet)
	Facade.swap_net(gmain, gnet)
	for main: Node in [hmain, gmain]:
		main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
		main.opr_army_manager.current_round = 1
		main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
		main.object_manager.host_free_move = true   # Move All enabled so guest can lift host's wagon
		SoloHarness.instant(main)
		SoloHarness.fast(main)
		SoloHarness.auto_saves(main)
		SoloHarness.lesson_paused(main)

	_tables.append({"main": hmain, "net": hnet, "real_net": hreal})
	_tables.append({"main": gmain, "net": gnet, "real_net": greal})
	return {"hmain": hmain, "gmain": gmain, "hnet": hnet, "gnet": gnet}


func _make_unit(main: Node, sys: String, pid: int, uid: String, uname: String, count: int,
		x_in: float, z_in: float, base_nid: int, rules: Array = [], regiment := false) -> GameUnit:
	var gu := ParityTable._make_unit(main, {
		"player": pid, "name": uname, "models": count, "x_in": x_in, "z_step_in": 1.2,
		"tough": 6 if not rules.is_empty() else 1, "quality": 4, "defense": 4,
		"game_system": sys, "faction_folder": "robot_legions", "rules": rules,
	}, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": count, "rules": []})
	for k in main.opr_army_manager.game_units.keys():
		if main.opr_army_manager.game_units[k] == gu:
			main.opr_army_manager.game_units.erase(k)
			break
	gu.unit_id = uid
	main.opr_army_manager.game_units[uid] = gu
	if regiment:
		gu.unit_properties.merge({"regiment_mode": true, "base_size_round": 25, "base_width_mm": 25, "base_depth_mm": 25}, true)
	for i in gu.models.size():
		var mi := gu.models[i] as ModelInstance
		mi.model_index = i
		mi.node.reparent(main.object_manager)
		mi.node.add_to_group("selectable")
		mi.node.add_to_group("opr_unit")
		mi.node.global_position = Vector3(x_in * INCH + float(i % 5) * 0.03, mi.node.global_position.y, z_in * INCH + float(i / 5) * 0.03)
		mi.node.set_meta("network_id", base_nid + i)
		mi.node.set_meta("model_instance", mi)
		mi.node.set_meta("model_index", i)
		mi.node.set_meta("game_unit", gu)
		mi.node.set_meta("opr_player_id", pid)
	if regiment:
		main.opr_army_manager.form_regiment(gu)
		var tray: RegimentTray = main.opr_army_manager.regiments[uid].tray
		tray.set_meta("network_id", base_nid + 50)
		tray.set_meta("game_unit", gu)
		tray.set_meta("opr_player_id", pid)
	return gu


func _assert_block_on_ground(main: Node, gu: GameUnit, ground_y: float, carrier_rest: Vector3, label: String) -> void:
	var tray: RegimentTray = main.opr_army_manager.regiments[gu.unit_id].tray
	assert_object(main.opr_army_manager.transport_of(gu)).override_failure_message("%s: still aboard" % label).is_null()
	assert_float(tray.global_position.y).override_failure_message(
		"%s: tray lifted to %.4f instead of ground %.4f" % [label, tray.global_position.y, ground_y]).is_equal_approx(ground_y, 0.005)
	var flat_dist := Vector2(tray.global_position.x - carrier_rest.x, tray.global_position.z - carrier_rest.z).length() / INCH
	assert_float(flat_dist).override_failure_message("%s: tray %.2f\" from resting carrier" % [label, flat_dist]).is_between(0.5, 7.5)
	for m: ModelInstance in gu.get_alive_models():
		assert_float(m.node.global_position.y).override_failure_message(
			"%s: seat lifted to %.4f instead of ground %.4f" % [label, m.node.global_position.y, ground_y]).is_equal_approx(ground_y, 0.005)


func _assert_loose_on_ground(main: Node, gu: GameUnit, ground_y: float, carrier_rest: Vector3, label: String) -> void:
	assert_object(main.opr_army_manager.transport_of(gu)).override_failure_message("%s: still aboard" % label).is_null()
	for m: ModelInstance in gu.get_alive_models():
		assert_float(m.node.global_position.y).override_failure_message(
			"%s: model lifted to %.4f instead of ground %.4f" % [label, m.node.global_position.y, ground_y]).is_equal_approx(ground_y, 0.005)
		var flat_dist := Vector2(m.node.global_position.x - carrier_rest.x, m.node.global_position.z - carrier_rest.z).length() / INCH
		assert_float(flat_dist).override_failure_message("%s: model %.2f\" from resting carrier" % [label, flat_dist]).is_between(0.5, 7.0)


func test_unloading_block_while_guest_holds_wagon_lifted_lands_at_ground_on_both_tables(
		drop_elsewhere: bool, test_parameters := [[false], [true]]) -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_AOFR_BLOCK_MOVE
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var h_guards := _make_unit(hmain, "aofr", 1, "u_guards", "Guards", 5, 10.0, 4.0, 9100, [], true)
	var g_guards := _make_unit(gmain, "aofr", 1, "u_guards", "Guards", 5, 10.0, 4.0, 9100, [], true)
	var h_wagon := _make_unit(hmain, "aofr", 1, "u_wagon", "Wagon", 1, 10.0, 0.0, 9200, ["Transport(11)"])
	var g_wagon := _make_unit(gmain, "aofr", 1, "u_wagon", "Wagon", 1, 10.0, 0.0, 9200, ["Transport(11)"])
	assert_bool(hmain.opr_army_manager.set_unit_embarked(h_guards, h_wagon, true)).is_true()
	assert_bool(gmain.opr_army_manager.set_unit_embarked(g_guards, g_wagon, true)).is_true()
	await E2EBoot.settle(get_tree(), 3)

	var h_wnode: Node3D = h_wagon.models[0].node
	var g_wnode: Node3D = g_wagon.models[0].node
	var rest_pos := h_wnode.global_position
	var ground_y := rest_pos.y
	var lifted_pos := Vector3(rest_pos.x + 8.0 * INCH, ground_y + LIFT_M, rest_pos.z)

	# Guest lifts host's wagon in Y and sideways via Move All; host receives the live preview.
	Facade.start_drag_and_preview(gmain, g_wnode, lifted_pos)
	await E2EBoot.settle(get_tree(), 2)
	assert_float(h_wnode.global_position.y).override_failure_message("fixture: host did not receive lifted preview").is_equal_approx(ground_y + LIFT_M, 0.002)

	# Host unloads Guards while guest still holds the wagon lifted in the air.
	Facade.disembark_unit(hmain, h_guards)
	await E2EBoot.settle(get_tree(), 4)
	_assert_block_on_ground(hmain, h_guards, ground_y, rest_pos, "host during lift")
	_assert_block_on_ground(gmain, g_guards, ground_y, rest_pos, "guest during lift")

	# Guest cancels OR drops the wagon elsewhere: Guards stay at ground height on both tables.
	var drop_pos := Vector3(rest_pos.x + 8.0 * INCH, ground_y, rest_pos.z)
	Facade.end_drag(gmain, not drop_elsewhere, drop_pos)
	await E2EBoot.settle(get_tree(), 4)
	_assert_block_on_ground(hmain, h_guards, ground_y, rest_pos, "host after end_drag")
	_assert_block_on_ground(gmain, g_guards, ground_y, rest_pos, "guest after end_drag")


func test_unloading_loose_unit_while_guest_holds_transport_lifted_lands_at_ground_on_both_tables(
		drop_elsewhere: bool, test_parameters := [[false], [true]]) -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var h_inf := _make_unit(hmain, "gf", 1, "u_inf", "Infantry", 3, 10.0, 4.0, 9300)
	var g_inf := _make_unit(gmain, "gf", 1, "u_inf", "Infantry", 3, 10.0, 4.0, 9300)
	var h_tr := _make_unit(hmain, "gf", 1, "u_truck", "Truck", 1, 10.0, 0.0, 9400, ["Transport(6)"])
	var g_tr := _make_unit(gmain, "gf", 1, "u_truck", "Truck", 1, 10.0, 0.0, 9400, ["Transport(6)"])
	assert_bool(hmain.opr_army_manager.set_unit_embarked(h_inf, h_tr, true)).is_true()
	assert_bool(gmain.opr_army_manager.set_unit_embarked(g_inf, g_tr, true)).is_true()
	await E2EBoot.settle(get_tree(), 3)

	var h_tnode: Node3D = h_tr.models[0].node
	var g_tnode: Node3D = g_tr.models[0].node
	var rest_pos := h_tnode.global_position
	var ground_y := rest_pos.y
	var lifted_pos := Vector3(rest_pos.x + 8.0 * INCH, ground_y + LIFT_M, rest_pos.z)

	# Guest lifts host's transport in Y and sideways via Move All; host receives the live preview.
	Facade.start_drag_and_preview(gmain, g_tnode, lifted_pos)
	await E2EBoot.settle(get_tree(), 2)
	assert_float(h_tnode.global_position.y).override_failure_message("fixture: host did not receive lifted preview").is_equal_approx(ground_y + LIFT_M, 0.002)

	# Host unloads loose Infantry while guest still holds the transport lifted in the air.
	Facade.disembark_unit(hmain, h_inf)
	await E2EBoot.settle(get_tree(), 4)
	_assert_loose_on_ground(hmain, h_inf, ground_y, rest_pos, "host during lift")
	_assert_loose_on_ground(gmain, g_inf, ground_y, rest_pos, "guest during lift")

	# Guest cancels OR drops the transport elsewhere: Infantry stay at ground height on both tables.
	var drop_pos := Vector3(rest_pos.x + 8.0 * INCH, ground_y, rest_pos.z)
	Facade.end_drag(gmain, not drop_elsewhere, drop_pos)
	await E2EBoot.settle(get_tree(), 4)
	_assert_loose_on_ground(hmain, h_inf, ground_y, rest_pos, "host after end_drag")
	_assert_loose_on_ground(gmain, g_inf, ground_y, rest_pos, "guest after end_drag")
