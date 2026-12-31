extends GdUnitTestSuite
## Drop-time separation resolution (1" push, enemy snap, and anti-stacking) reads non-dragged
## obstacles at their resting pose, never at a remote partner's drag or turn preview.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const NetworkManager := preload("res://scripts/network_manager.gd")

const INCH := 0.0254


class WiredNet extends NetworkManager:
	var my_peer := 1
	var my_slot := 1
	var _remote_sender := 0
	var peers_by_id: Dictionary = {}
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


var _root_before: Array = []
var _tables: Array = []
var _next_net_id := 9100


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	ActionReservation.reset()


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
	SoloController.deploy_sides.clear()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	await E2EBoot.flush_pending_frees(get_tree())


func _boot_pair() -> Dictionary:
	var hrun: GdUnitSceneRunner = scene_runner("res://scenes/main.tscn")
	await hrun.simulate_frames(2)
	var hmain: Node = hrun.scene()
	var grun: GdUnitSceneRunner = scene_runner("res://scenes/main.tscn")
	await grun.simulate_frames(2)
	var gmain: Node = grun.scene()

	var hnet := WiredNet.new()
	hnet.is_host = true
	hnet.my_peer = 1
	hnet.my_slot = 1
	hnet.connected_peers.assign([42])
	hnet.validated_peers = {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42}
	hnet.table_number.open_room()

	var gnet := WiredNet.new()
	gnet.is_host = false
	gnet.my_peer = 42
	gnet.my_slot = 2
	gnet.peer_to_slot = {1: 1, 42: 2}
	gnet.slot_to_peer = {1: 1, 2: 42}
	gnet.table_number.take_over(hnet.table_number.wire())

	hnet.peers_by_id = {42: gnet}
	gnet.peers_by_id = {1: hnet}

	for entry in [[hmain, hnet], [gmain, gnet]]:
		var m: Node = entry[0]
		var n: WiredNet = entry[1]
		var real_net: Node = m.network_manager
		n.army_manager = m.opr_army_manager
		m.add_child(n)
		Facade.wire_net_signals(m, n)
		m.network_manager = n
		m.radial_menu_controller.network_manager = n
		m.object_manager._network_manager = n
		_tables.append({"main": m, "net": n, "real_net": real_net})
		m.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
		m.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
		m.opr_army_manager.model_library = null
	return {"hrun": hrun, "hmain": hmain, "hnet": hnet, "grun": grun, "gmain": gmain, "gnet": gnet}


func _add_unit(pair: Dictionary, pid: int, uid: String, title: String, positions: Array) -> Dictionary:
	var out := {}
	var base_net := _next_net_id
	_next_net_id += positions.size() + 2
	for key in ["hmain", "gmain"]:
		var m: Node = pair[key]
		var gu := E2EBoot.make_unit(m, pid, title, positions)
		m.opr_army_manager.game_units.erase(gu.unit_id)
		gu.unit_id = uid
		gu.unit_properties["unit_id"] = uid
		gu.unit_properties["player_id"] = pid
		gu.unit_properties["unit_name"] = title
		gu.unit_properties["base_size_round"] = 25
		gu.unit_properties["game_system"] = "gf"
		m.opr_army_manager.game_units[uid] = gu
		for i in gu.models.size():
			var mi: ModelInstance = gu.models[i]
			mi.model_index = i
			mi.node.set_meta("model_instance", mi)
			mi.node.set_meta("network_id", base_net + i)
			if mi.node.get_parent() != m.object_manager:
				mi.node.reparent(m.object_manager)
		out[key] = gu
	return out


func _drop_node(main: Node, node: Node3D, to_pos: Vector3) -> void:
	var om: Node3D = main.object_manager
	om.select_objects([node])
	Facade.begin_local_drag(main, node, to_pos)
	om.put_down(false)


func _settle_both(pair: Dictionary, frames: int = 3) -> void:
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(frames)
	await (pair["grun"] as GdUnitSceneRunner).simulate_frames(frames)


## 1. Partner hovers a 25 mm base over empty deployment ground (resting far away); host releases
##    another 25 mm base 5 mm from the preview centre, then partner cancels. The host's drop must
##    land where it was released on both tables, never pushed sideways by the phantom preview.
func test_partner_hover_preview_does_not_push_host_drop_sideways() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var gnet: WiredNet = pair["gnet"]
	var guest_rest := Vector3(0.6, 0.0, 0.2)
	var host_start := Vector3(-0.4, 0.0, 0.2)
	var preview_spot := Vector3(0.0, 0.0, 0.2)
	var drop_spot := Vector3(0.005, 0.0, 0.2)

	var h_unit := _add_unit(pair, 1, "u_sep1_h", "HostDrop", [host_start])
	var g_unit := _add_unit(pair, 2, "u_sep1_g", "GuestHover", [guest_rest])
	var h_node: Node3D = (h_unit["hmain"] as GameUnit).models[0].node
	var h_node_on_g: Node3D = (h_unit["gmain"] as GameUnit).models[0].node
	var g_node: Node3D = (g_unit["gmain"] as GameUnit).models[0].node
	var g_nid := int(g_node.get_meta("network_id"))

	# Guest hovers its 25 mm base at preview_spot; host receives the drag preview.
	Facade.begin_local_drag(gmain, g_node, preview_spot)
	gnet.broadcast_move_preview_batch([g_nid, preview_spot.x, preview_spot.y, preview_spot.z])
	await _settle_both(pair)

	# Host drops its 25 mm base 5 mm from the preview centre (empty ground at rest), then guest cancels.
	_drop_node(hmain, h_node, drop_spot)
	gmain.object_manager.put_down(true, true)
	await _settle_both(pair)

	assert_float(Vector2(h_node.global_position.x, h_node.global_position.z).distance_to(Vector2(drop_spot.x, drop_spot.z))).override_failure_message(
		"Host drop must stay where released, not pushed sideways by partner's hover preview").is_less(0.001)
	assert_float(Vector2(h_node_on_g.global_position.x, h_node_on_g.global_position.z).distance_to(Vector2(drop_spot.x, drop_spot.z))).override_failure_message(
		"Guest must also receive the un-displaced host landing").is_less(0.001)


## 2. Opposite direction: partner's 25 mm base rests on the table and partner hovers it far away.
##    Host drops another 25 mm base 5 mm from the resting spot, then partner cancels. Separation
##    must clear the resting base so both bases stay non-overlapping once the partner cancels.
func test_drop_on_partner_resting_spot_while_hovered_away_clears_resting_base() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var gnet: WiredNet = pair["gnet"]
	var guest_rest := Vector3(0.0, 0.0, 0.2)
	var far_hover := Vector3(0.6, 0.0, 0.2)
	var host_start := Vector3(-0.4, 0.0, 0.2)
	var drop_spot := Vector3(0.005, 0.0, 0.2)

	var h_unit := _add_unit(pair, 1, "u_sep2_h", "HostDropRest", [host_start])
	var g_unit := _add_unit(pair, 2, "u_sep2_g", "GuestLiftAway", [guest_rest])
	var h_node: Node3D = (h_unit["hmain"] as GameUnit).models[0].node
	var g_node: Node3D = (g_unit["gmain"] as GameUnit).models[0].node
	var g_node_on_h: Node3D = (g_unit["hmain"] as GameUnit).models[0].node
	var g_nid := int(g_node.get_meta("network_id"))

	Facade.begin_local_drag(gmain, g_node, far_hover)
	gnet.broadcast_move_preview_batch([g_nid, far_hover.x, far_hover.y, far_hover.z])
	await _settle_both(pair)

	_drop_node(hmain, h_node, drop_spot)
	gmain.object_manager.put_down(true, true)
	await _settle_both(pair)

	var dist := Vector2(h_node.global_position.x, h_node.global_position.z).distance_to(
		Vector2(g_node_on_h.global_position.x, g_node_on_h.global_position.z))
	assert_float(dist).override_failure_message(
		"Host drop must push clear of partner's resting 25 mm base (>= 25 mm centre-to-centre)").is_greater_equal(0.0245)


## 3. Same-unit Phase 2 anti-stacking: with Move all models enabled, partner hovers model B of
##    host's unit over empty ground while host drops model A 5 mm from that preview. Anti-stacking
##    must read model B at rest and leave model A at its released spot.
func test_same_unit_partner_preview_does_not_trigger_anti_stacking_push() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var gnet: WiredNet = pair["gnet"]
	hmain.object_manager.host_free_move = true
	gmain.object_manager.host_free_move = true

	var rest_a := Vector3(-0.4, 0.0, 0.2)
	var rest_b := Vector3(0.5, 0.0, 0.2)
	var preview_b := Vector3(0.0, 0.0, 0.2)
	var drop_a := Vector3(0.005, 0.0, 0.2)

	var unit := _add_unit(pair, 1, "u_sep3", "SameUnitStack", [rest_a, rest_b])
	var ha: Node3D = (unit["hmain"] as GameUnit).models[0].node
	var gb: Node3D = (unit["gmain"] as GameUnit).models[1].node
	var b_nid := int(gb.get_meta("network_id"))

	Facade.begin_local_drag(gmain, gb, preview_b)
	gnet.broadcast_move_preview_batch([b_nid, preview_b.x, preview_b.y, preview_b.z])
	await _settle_both(pair)

	_drop_node(hmain, ha, drop_a)
	gmain.object_manager.put_down(true, true)
	await _settle_both(pair)

	assert_float(Vector2(ha.global_position.x, ha.global_position.z).distance_to(Vector2(drop_a.x, drop_a.z))).override_failure_message(
		"Phase 2 anti-stacking must not push model A away from partner's hover preview of model B").is_less(0.001)


## 4. Enemy 1" separation / contact snap (Phase 1) in play: partner hovers an enemy model 0.4" from
##    our release spot while it rests far away. Our drop must not snap to or be pushed 1" away from
##    the phantom preview.
func test_enemy_hover_preview_does_not_snap_or_push_friendly_drop() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var gnet: WiredNet = pair["gnet"]
	for m in [hmain, gmain]:
		m.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING

	var enemy_rest := Vector3(0.6, 0.0, 0.2)
	var enemy_hover := Vector3(0.0, 0.0, 0.2)
	var host_start := Vector3(-0.3, 0.0, 0.2)
	# 0.15" edge-to-edge from enemy_hover — inside enemy base-contact snap and 1" push band.
	var drop_spot := Vector3(0.025 + 0.15 * INCH, 0.0, 0.2)

	var h_unit := _add_unit(pair, 1, "u_sep4_h", "HostAdvance", [host_start])
	var g_unit := _add_unit(pair, 2, "u_sep4_g", "EnemyHover", [enemy_rest])
	var h_node: Node3D = (h_unit["hmain"] as GameUnit).models[0].node
	var g_node: Node3D = (g_unit["gmain"] as GameUnit).models[0].node
	var g_nid := int(g_node.get_meta("network_id"))

	Facade.begin_local_drag(gmain, g_node, enemy_hover)
	gnet.broadcast_move_preview_batch([g_nid, enemy_hover.x, enemy_hover.y, enemy_hover.z])
	await _settle_both(pair)

	_drop_node(hmain, h_node, drop_spot)
	gmain.object_manager.put_down(true, true)
	await _settle_both(pair)

	assert_float(Vector2(h_node.global_position.x, h_node.global_position.z).distance_to(Vector2(drop_spot.x, drop_spot.z))).override_failure_message(
		"Phase 1 enemy snap/1\" push must ignore partner's hover preview and leave our drop where released").is_less(0.001)
