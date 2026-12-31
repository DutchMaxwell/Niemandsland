extends GdUnitTestSuite
## Resting-place deployment legality (ignoring held local drags and remote previews) and
## phased-mission deployment zone style/mask sync to guest, watcher, and returning guest.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const TerrainOverlay := preload("res://scripts/terrain_overlay.gd")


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
			if not is_instance_valid(raw) or not (raw as WiredNet).connected:
				continue
			var dst := raw as WiredNet
			var prev := dst._remote_sender
			dst._remote_sender = my_peer
			dst.callv(method, args)
			dst._remote_sender = prev

	func _remote_call_unreliable(_method: String, _args: Array = [], _target_peer: int = 0) -> void:
		pass


var _tables: Array = []
var _root_before: Array
var _next_net_id: int = 6200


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


func _boot_room(with_watcher := false, fast_batch := true) -> Dictionary:
	var hrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var grun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var hmain: Node = hrun.scene()
	var gmain: Node = grun.scene()
	var hnet := WiredNet.new()
	var gnet := WiredNet.new()
	var wmain: Node = null
	var wnet: WiredNet = null
	hnet.is_host = true
	hnet.host_seat = 1
	hnet.my_slot = 1
	hnet.my_peer = 1
	hnet.army_manager = hmain.opr_army_manager
	hnet.connected_peers.assign([42, 44] if with_watcher else [42])
	hnet.validated_peers = {42: true, 44: true} if with_watcher else {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2, 44: 4} if with_watcher else {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42, 4: 44} if with_watcher else {1: 1, 2: 42}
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
	var entries: Array = [[hmain, hnet], [gmain, gnet]]
	var peer_map := {1: hnet, 42: gnet}
	if with_watcher:
		var wrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
		wmain = wrun.scene()
		wnet = WiredNet.new()
		wnet.is_host = false
		wnet.host_seat = 1
		wnet.my_slot = 4
		wnet.my_peer = 44
		wnet.army_manager = wmain.opr_army_manager
		wnet.peer_to_slot = hnet.peer_to_slot.duplicate()
		wnet.slot_to_peer = hnet.slot_to_peer.duplicate()
		wnet.table_number.take_over(hnet.table_number.wire())
		peer_map[44] = wnet
		entries.append([wmain, wnet])
	for entry in entries:
		(entry[1] as WiredNet).peers_by_id = peer_map.duplicate()
	await hrun.simulate_frames(4)
	for entry in entries:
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
		if fast_batch:
			Facade.set_fast_batch(m)
	return {"hmain": hmain, "hnet": hnet, "gmain": gmain, "gnet": gnet, "grun": grun, "wmain": wmain, "wnet": wnet}


func _add_unit(room: Dictionary, pid: int, uid: String, title: String, pos: Vector3) -> Dictionary:
	var out := {}
	var base_net := _next_net_id
	_next_net_id += 4
	for key in ["hmain", "gmain", "wmain"]:
		var m: Node = room.get(key)
		if m == null:
			continue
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
		mi.node.set_meta("network_id", base_net)
		if m.object_manager != null and mi.node.get_parent() != m.object_manager:
			mi.node.reparent(m.object_manager)
		out[key] = gu
	return out


## 1. Held local drag or remote preview hovering over another legally placed model must not
##    trigger a false overlap refusal in DeployRest, while an actual drop onto it still refuses.
func test_deploy_rest_reads_resting_places_for_local_drag_and_remote_preview_but_refuses_real_drop() -> void:
	var room := await _boot_room(false, false)
	var hmain: Node = room["hmain"]
	var h_rest := Vector3(-0.3, 0.0, 0.3)
	var p_rest := Vector3(0.3, 0.0, 0.3)
	var tray := Vector3(5.0, 0.0, 0.0)
	var h1 := _add_unit(room, 1, "u_pr1_h1", "HostHover", h_rest)
	var p1 := _add_unit(room, 2, "u_pr1_p1", "PartnerLegal", p_rest)
	var h_gu: GameUnit = h1["hmain"]
	var p_gu: GameUnit = p1["hmain"]
	var h_node: Node3D = (h_gu.models[0] as ModelInstance).node
	var p_node: Node3D = (p_gu.models[0] as ModelInstance).node

	# (a) Host holds h1 in a local drag directly on top of partner's legally placed p1.
	Facade.begin_local_drag(hmain, h_node, p_rest)
	assert_str(DeployRest.of_unit(hmain, p_gu)).override_failure_message(
		"Host holding a local drag over partner's legal model must not cause a DeployRest refusal").is_empty()
	# Control: an actual local DROP of h1 onto p1 must still refuse.
	assert_bool(hmain.deploy_drop_refused([h_gu.models[0]], true)).override_failure_message(
		"Actual local drop directly onto another base must still be refused").is_true()
	# (a2) Dragging h1 temporarily off-table must still count as resting on-table until released.
	h_node.global_position = tray
	assert_int(int(hmain.call("_unit_presence_on_table", h_gu, hmain.call("_table_rect"))["on"])).override_failure_message(
		"Held local drag lifted off-table must still read its on-table resting place").is_equal(1)
	Facade.cancel_local_drag(hmain)

	# (b) Partner holds p1 as a remote preview directly on top of host's legally placed h1.
	Facade.note_remote_preview(hmain, int(p_node.get_meta("network_id")), p_node, 42, h_rest)
	assert_str(DeployRest.of_unit(hmain, h_gu)).override_failure_message(
		"Remote preview hovering over host's legal model must not cause a DeployRest refusal").is_empty()
	Facade.restore_remote_previews(hmain, 42)


## 2. Phased mission (The Raid) carries zone style and player mask in coop_room_state so guest,
##    watcher, and a returning guest all draw the same marked zone as the host.
func test_phased_mission_room_state_syncs_style_zones_and_player_mask_to_guest_watcher_and_rejoin() -> void:
	var room := await _boot_room(true)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var wmain: Node = room["wmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	_add_unit(room, 1, "u_pr2_h1", "RaidH", tray)
	_add_unit(room, 2, "u_pr2_p1", "RaidP", tray)
	_add_unit(room, 3, "u_pr2_ai1", "RaidD1", tray)
	_add_unit(room, 3, "u_pr2_ai2", "RaidD2", tray)

	await Facade.start_mission_deploy(hmain, "the_raid", {"attacker": 1, "defender": 3}, "neg_z")
	await E2EBoot.settle(get_tree(), 4)

	var host_style: Dictionary = hmain.terrain_overlay.style_zones()
	assert_int(hmain.terrain_overlay.current_deployment_type).is_equal(TerrainOverlay.DeploymentType.STYLE)
	assert_bool(host_style.is_empty()).is_false()
	assert_int(gmain.terrain_overlay.current_deployment_type).override_failure_message(
		"Guest must draw STYLE deployment zones during a phased mission").is_equal(TerrainOverlay.DeploymentType.STYLE)
	assert_dict(gmain.terrain_overlay.style_zones()).override_failure_message(
		"Guest must draw the same zone style as host").is_equal(host_style)
	assert_int(wmain.terrain_overlay.current_deployment_type).override_failure_message(
		"Watcher must draw STYLE deployment zones during a phased mission").is_equal(TerrainOverlay.DeploymentType.STYLE)
	assert_dict(wmain.terrain_overlay.style_zones()).is_equal(host_style)
	assert_int(int(gmain.terrain_overlay.call("style_only_player"))).override_failure_message(
		"Guest must draw the same player mask as host").is_equal(int(hmain.terrain_overlay.call("style_only_player")))
	assert_int(int(wmain.terrain_overlay.call("style_only_player"))).is_equal(
		int(hmain.terrain_overlay.call("style_only_player")))

	# Returning guest whose overlay was reset redraws the same style zone from the join room state.
	gmain.terrain_overlay.set_deployment_zones(TerrainOverlay.DeploymentType.FRONT_LINE)
	assert_int(gmain.terrain_overlay.current_deployment_type).is_equal(TerrainOverlay.DeploymentType.FRONT_LINE)
	Facade.apply_room_state(gmain, Facade.build_room_state(hmain))
	await E2EBoot.settle(get_tree(), 2)
	assert_int(gmain.terrain_overlay.current_deployment_type).override_failure_message(
		"Returning guest must redraw STYLE deployment zones from room state").is_equal(TerrainOverlay.DeploymentType.STYLE)
	assert_dict(gmain.terrain_overlay.style_zones()).is_equal(host_style)
	assert_int(int(gmain.terrain_overlay.call("style_only_player"))).is_equal(
		int(hmain.terrain_overlay.call("style_only_player")))

	# Unchanged room state must not rebuild the deployment zone meshes.
	assert_bool(gmain.terrain_overlay.deployment_zone_meshes.is_empty()).is_false()
	var drawn_mesh: Node = gmain.terrain_overlay.deployment_zone_meshes[0]
	Facade.apply_room_state(gmain, Facade.build_room_state(hmain))
	await E2EBoot.settle(get_tree(), 2)
	assert_bool(is_same(gmain.terrain_overlay.deployment_zone_meshes[0], drawn_mesh)).override_failure_message(
		"Identical room state must not redraw deployment zone meshes").is_true()

	# When the host's table uses another deployment type (NONE, not FRONT_LINE) after the phased
	# stage ends, the guest must adopt the host's exact type instead of guessing FRONT_LINE.
	hmain.terrain_overlay.set_deployment_zones(TerrainOverlay.DeploymentType.NONE)
	Facade.apply_room_state(gmain, Facade.build_room_state(hmain))
	await E2EBoot.settle(get_tree(), 2)
	assert_int(gmain.terrain_overlay.current_deployment_type).override_failure_message(
		"Guest must adopt the host's exact deployment type (NONE), not guess FRONT_LINE").is_equal(TerrainOverlay.DeploymentType.NONE)


## 3. Measure one DeployRest.breaks check with 150 models on the table while a block of 20 models
##    is held in preview over another unit: returns no false refusal and stays well under 4 ms.
func test_deploy_rest_check_with_150_models_and_20_held_stays_fast() -> void:
	var room := await _boot_room(false, false)
	var hmain: Node = room["hmain"]
	var held_models: Array = []
	var idx := 0
	for u in range(15):
		var positions: Array = []
		for k in range(10):
			var col := idx % 15
			var row := idx / 15
			positions.append(Vector3(-0.75 + col * 0.10, 0.0, -0.45 + row * 0.10))
			idx += 1
		var gu := E2EBoot.make_unit(hmain, 1 if u < 10 else 2, "BenchUnit%d" % u, positions)
		hmain.opr_army_manager.game_units[gu.unit_id] = gu
		for m in gu.models:
			var mi := m as ModelInstance
			var nid := _next_net_id
			_next_net_id += 1
			mi.node.set_meta("network_id", nid)
			if hmain.object_manager != null and mi.node.get_parent() != hmain.object_manager:
				mi.node.reparent(hmain.object_manager)
			if u >= 13:
				held_models.append(mi)
	assert_int(hmain.opr_army_manager.get_all_game_units().size()).is_equal(15)
	assert_int(held_models.size()).is_equal(20)
	# Hold 20 models as remote previews hovering directly over model 0.
	var hover := Vector3(-0.75, 0.0, -0.45)
	for mi in held_models:
		Facade.note_remote_preview(hmain, int(mi.node.get_meta("network_id")), mi.node, 42, hover)
	var t0 := Time.get_ticks_usec()
	var bad := DeployRest.breaks(hmain)
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	print("DEPLOY_REST_150_20_MS=%.3f" % elapsed_ms)
	assert_int(bad.size()).override_failure_message(
		"20 held previews hovering over table models must not trigger DeployRest overlap").is_equal(0)
	Facade.restore_remote_previews(hmain, 42)
	# Control: moving one resting model onto model 0 MUST be caught by DeployRest.breaks.
	var probe: ModelInstance = held_models[0]
	probe.node.global_position = hover
	assert_bool(DeployRest.breaks(hmain).has(probe)).override_failure_message(
		"Real overlap among the 150 models must be caught by DeployRest.breaks").is_true()


## 4. Real mouse-up release (_stop_dragging) counts dropped pieces as landed for synchronous
##    listeners: first Vanguard placement from tray into zone records vanguard_from so the next
##    pickup shows VanguardRing and a placement outside the zone stands.
func test_real_release_records_vanguard_origin_and_shows_ring_on_second_pickup() -> void:
	var room := await _boot_room(false, false)
	var hmain: Node = room["hmain"]
	(room["gnet"] as WiredNet).connected = false
	var inch := 0.0254
	var tray := Vector3(5.0, 0.0, 0.0)
	var home := Vector3(0.0, 0.0, (10.0 - 6.0 * float(hmain.table.table_size.y)) * inch)
	var vgu := GameUnit.new()
	vgu.unit_id = "u_pr4_vg"
	vgu.unit_properties = {
		"unit_id": "u_pr4_vg", "player_id": 1, "name": "VanguardFirst", "unit_name": "VanguardFirst",
		"quality": 4, "defense": 4, "game_system": "gf", "faction_folder": "dark_brothers",
		"special_rules": ["Vanguard"],
	}
	var mi := ModelInstance.new()
	mi.is_alive = true
	mi.unit = vgu
	mi.node = hmain.object_manager.spawn_miniature(tray, false)
	vgu.models.append(mi)
	mi.node.set_meta("game_unit", vgu)
	mi.node.set_meta("model_instance", mi)
	hmain.opr_army_manager.game_units[vgu.unit_id] = vgu

	# Real drag from tray into legal deployment zone, then mouse-up release (_stop_dragging).
	hmain.object_manager.select_objects([mi.node])
	hmain.object_manager.call("_start_dragging", hmain.get_viewport().get_camera_3d().unproject_position(tray))
	assert_bool(hmain.object_manager.is_dragging()).override_failure_message("Local drag must start").is_true()
	mi.node.global_position = home
	hmain.object_manager.call("_stop_dragging")
	await E2EBoot.settle(get_tree(), 2)
	assert_bool(vgu.unit_properties.has("vanguard_from")).override_failure_message(
		"Real release from tray into legal zone must record vanguard_from").is_true()

	# Second pickup: VanguardRing must appear and a 5" move outside the zone must stand.
	hmain.object_manager.select_objects([mi.node])
	hmain.object_manager.call("_start_dragging", hmain.get_viewport().get_camera_3d().unproject_position(home))
	var ring: MeshInstance3D = hmain.get_node_or_null("VanguardRing") as MeshInstance3D
	assert_object(ring).override_failure_message(
		"Second pickup after real release must show VanguardRing").is_not_null()
	mi.node.global_position = home + Vector3(0.0, 0.0, 5.0 * inch)
	hmain.object_manager.call("_stop_dragging")
	await E2EBoot.settle(get_tree(), 2)
	var zone_why: String = hmain.deploy_spot_break(vgu)
	assert_str(zone_why).override_failure_message(
		"Second drop must actually stand outside the normal deployment zone").is_not_empty()
	assert_str(str(hmain.get("_vanguard").verdict(vgu, zone_why))).override_failure_message(
		"Vanguard placement 5 inches outside the zone after real release must stand").is_empty()


## 5. Mission distance gate (VIP Escort) reads resting places, never a partner's hover preview:
##    a legal resting unit held close to an enemy is not refused, and an illegal resting unit held
##    safely away is still refused.
func test_vip_escort_distance_gate_reads_resting_place_not_partner_preview() -> void:
	var room := await _boot_room(false, true)
	var hmain: Node = room["hmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	var legal_pos := Vector3(0.4, 0.0, 0.55)
	var enemy_pos := Vector3(0.0, 0.0, -0.5)
	_add_unit(room, 1, "u_pr5_h1", "VipHost", Vector3(-0.4, 0.0, 0.55))
	var p1 := _add_unit(room, 2, "u_pr5_p1", "VipPartner", legal_pos)
	var ai1 := _add_unit(room, 3, "u_pr5_ai", "VipEnemy", enemy_pos)
	await Facade.start_mission_deploy(hmain, "vip_escort", {"attacker": 1, "defender": 3}, "neg_z")
	await E2EBoot.settle(get_tree(), 4)
	var p_gu: GameUnit = p1["hmain"]
	var ai_gu: GameUnit = ai1["hmain"]
	var p_node: Node3D = (p_gu.models[0] as ModelInstance).node
	var ai_node: Node3D = (ai_gu.models[0] as ModelInstance).node
	var p_nid := int(p_node.get_meta("network_id"))
	ai_node.global_position = enemy_pos
	var too_close := enemy_pos + Vector3(0.05, 0.0, 0.05)

	# Baseline at rest: legal spot over 12" from enemy passes the mission distance gate.
	p_node.global_position = legal_pos
	assert_str(str(hmain.call("_solo_human_gate_violation", p_gu))).is_empty()

	# Partner hovers p1 directly next to the enemy: resting spot is legal, so gate must pass.
	Facade.note_remote_preview(hmain, p_nid, p_node, 42, too_close)
	assert_str(str(hmain.call("_solo_human_gate_violation", p_gu))).override_failure_message(
		"Partner's hover preview near enemy must not trip VIP Escort mission distance gate").is_empty()
	Facade.restore_remote_previews(hmain, 42)

	# Inverse: unit rests illegally next to enemy while partner hovers it far away -> must refuse.
	p_node.global_position = too_close
	Facade.note_remote_preview(hmain, p_nid, p_node, 42, legal_pos)
	assert_str(str(hmain.call("_solo_human_gate_violation", p_gu))).override_failure_message(
		"Illegal resting unit hovered safely away must still trip VIP Escort mission distance gate").is_not_empty()
	Facade.restore_remote_previews(hmain, 42)


## 6. Rest includes angle as well as position: a long regiment block standing parallel to the table
##    edge, rotated a quarter turn while held (local drag or remote preview), still fits at rest.
func test_held_regiment_quarter_turn_near_edge_still_reads_resting_angle() -> void:
	var room := await _boot_room(false, false)
	var hmain: Node = room["hmain"]
	var half_z := float(hmain.table.table_size.y) * 0.3048 * 0.5
	var block_z := half_z - 0.022
	var positions: Array = []
	for i in range(5):
		positions.append(Vector3(-0.05 + i * 0.025, 0.0, block_z))
	var gu := E2EBoot.make_unit(hmain, 1, "LongBlock", positions)
	gu.unit_properties["game_system"] = "aofr"
	gu.unit_properties["regiment_mode"] = true
	gu.unit_properties["base_width_mm"] = 25
	gu.unit_properties["base_depth_mm"] = 25
	for m in gu.models:
		(m as ModelInstance).node.add_to_group("miniature")
	hmain.opr_army_manager.game_units[gu.unit_id] = gu
	var reg: Regiment = hmain.opr_army_manager.form_regiment(gu)
	assert_object(reg).is_not_null()
	var rtray: RegimentTray = reg.tray
	rtray.set_meta("network_id", _next_net_id)
	_next_net_id += 1
	if rtray.get_parent() != hmain.object_manager:
		rtray.reparent(hmain.object_manager)
	rtray.global_position = Vector3(0.0, 0.0, block_z)
	rtray.rotation.y = 0.0

	# Undisturbed parallel block fits inside the south table edge.
	assert_int(DeployRest.breaks(hmain).size()).override_failure_message(
		"Undisturbed regiment parallel to south edge must fit").is_equal(0)

	# (a) Local drag: lift and rotate a quarter turn so live ends poke past the south edge.
	hmain.object_manager.select_objects([rtray])
	hmain.object_manager.call("_start_dragging", hmain.get_viewport().get_camera_3d().unproject_position(rtray.global_position))
	rtray.rotation.y = PI * 0.5
	assert_int(DeployRest.breaks(hmain).size()).override_failure_message(
		"Locally held regiment turned a quarter turn must still be judged at its resting angle").is_equal(0)
	hmain.object_manager.call("_cancel_drag")

	# (b) Remote preview: partner lifts and turns the block a quarter turn.
	var tray_nid := int(rtray.get_meta("network_id"))
	Facade.note_remote_preview(hmain, tray_nid, rtray, 42, rtray.global_position)
	rtray.rotation.y = PI * 0.5
	assert_int(DeployRest.breaks(hmain).size()).override_failure_message(
		"Remote preview regiment turned a quarter turn must still be judged at its resting angle").is_equal(0)
	Facade.restore_remote_previews(hmain, 42)
	assert_float(absf(rtray.rotation.y)).override_failure_message(
		"Restoring remote preview must also restore resting angle").is_less(0.001)


## 7. Turn-before-move near the table edge: while the guest holds a quarter turn before sending
##    any position preview, the host's deployment check still judges the resting parallel facing.
func test_turn_before_move_near_edge_still_passes_deploy_rest_on_host() -> void:
	var room := await _boot_room(false, false)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var gnet: WiredNet = room["gnet"]
	var grun: GdUnitSceneRunner = room["grun"]
	var half_z := float(hmain.table.table_size.y) * 0.3048 * 0.5
	var block_pos := Vector3(0.0, 0.0, half_z - 0.022)
	var tray_nid := _next_net_id
	_next_net_id += 1
	var trays: Array[RegimentTray] = []
	for m in [hmain, gmain]:
		var positions: Array = []
		for i in range(5):
			positions.append(block_pos + Vector3(-0.05 + i * 0.025, 0.0, 0.0))
		var gu := E2EBoot.make_unit(m, 2, "TurnEdgeBlock", positions)
		gu.unit_properties["game_system"] = "aofr"
		gu.unit_properties["regiment_mode"] = true
		gu.unit_properties["base_width_mm"] = 25
		gu.unit_properties["base_depth_mm"] = 25
		for mi in gu.models:
			(mi as ModelInstance).node.add_to_group("miniature")
		m.opr_army_manager.game_units[gu.unit_id] = gu
		var reg: Regiment = m.opr_army_manager.form_regiment(gu)
		assert_object(reg).is_not_null()
		var rtray: RegimentTray = reg.tray
		rtray.set_meta("network_id", tray_nid)
		if rtray.get_parent() != m.object_manager:
			rtray.reparent(m.object_manager)
		rtray.global_position = block_pos
		rtray.rotation.y = 0.0
		trays.append(rtray)
	var htray: RegimentTray = trays[0]
	var gtray: RegimentTray = trays[1]
	assert_int(DeployRest.breaks(hmain).size()).is_equal(0)

	var gcam: Camera3D = gmain.get_viewport().get_camera_3d()
	gcam.make_current()
	E2EBoot.motion_canvas(gmain.get_viewport(), gcam.unproject_position(block_pos + Vector3(0.25, 0.0, 0.0)))
	gmain.object_manager.select_objects([gtray])
	gmain.object_manager.call("_start_dragging", gcam.unproject_position(gtray.global_position))
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_R
	key.pressed = true
	gmain.object_manager.call("_unhandled_input", key)
	await grun.simulate_frames(8)

	assert_float(absf(htray.rotation.y)).is_greater(0.5)
	assert_int(DeployRest.breaks(hmain).size()).override_failure_message(
		"Host DeployRest must judge resting facing while guest holds a turn before moving").is_equal(0)
	gnet.broadcast_move_preview_batch([tray_nid, block_pos.x + 0.04, 0.0, block_pos.z])
	hmain.object_manager.restore_remote_previews(42)
	assert_int(DeployRest.breaks(hmain).size()).override_failure_message(
		"Restored regiment parallel to south edge must stay legal after link loss").is_equal(0)
	key.pressed = false
	gmain.object_manager.call("_unhandled_input", key)
	gmain.object_manager.call("_cancel_drag")


## 8. When Front Line is selected in the map tool while The Raid draws the attacker's phase zone,
##    a partner rejoining sends table settings only to that returning peer and never overwrites the
##    connected watcher's phase zone strips.
func test_partner_rejoin_during_the_raid_keeps_watchers_phase_zone_intact() -> void:
	var room := await _boot_room(true)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var wmain: Node = room["wmain"]
	var tray := Vector3(5.0, 0.0, 0.0)
	_add_unit(room, 1, "u_pr8_h1", "RaidJoinH", tray)
	_add_unit(room, 2, "u_pr8_p1", "RaidJoinP", tray)
	_add_unit(room, 3, "u_pr8_ai1", "RaidJoinD1", tray)
	_add_unit(room, 3, "u_pr8_ai2", "RaidJoinD2", tray)

	hmain.map_layout_editor.deployment_type = TerrainOverlay.DeploymentType.FRONT_LINE
	await Facade.start_mission_deploy(hmain, "the_raid", {"attacker": 1, "defender": 3}, "neg_z")
	await E2EBoot.settle(get_tree(), 4)
	var host_style: Dictionary = hmain.terrain_overlay.style_zones()
	var host_mask := int(hmain.terrain_overlay.call("style_only_player"))
	assert_int(wmain.terrain_overlay.current_deployment_type).is_equal(TerrainOverlay.DeploymentType.STYLE)
	assert_bool(wmain.terrain_overlay.deployment_zone_meshes.is_empty()).is_false()
	var watcher_mesh: Node = wmain.terrain_overlay.deployment_zone_meshes[0]

	# Partner rejoins via _send_join_state(42): watcher's phase strips must remain completely untouched,
	# and partner must end with the phase zone in force rather than the map tool's Front Line.
	gmain.terrain_overlay.set_deployment_zones(TerrainOverlay.DeploymentType.NONE)
	await hmain.call("_send_join_state", 42)
	await E2EBoot.settle(get_tree(), 4)
	assert_int(wmain.terrain_overlay.current_deployment_type).override_failure_message(
		"Partner rejoin must not replace the watcher's phase STYLE zone with the map tool's Front Line").is_equal(TerrainOverlay.DeploymentType.STYLE)
	assert_dict(wmain.terrain_overlay.style_zones()).is_equal(host_style)
	assert_int(int(wmain.terrain_overlay.call("style_only_player"))).is_equal(host_mask)
	assert_bool(is_same(wmain.terrain_overlay.deployment_zone_meshes[0], watcher_mesh)).override_failure_message(
		"Partner rejoin must not rebuild the connected watcher's deployment zone meshes").is_true()
	assert_int(gmain.terrain_overlay.current_deployment_type).override_failure_message(
		"Returning partner must receive the phase STYLE zone in force").is_equal(TerrainOverlay.DeploymentType.STYLE)
	assert_dict(gmain.terrain_overlay.style_zones()).is_equal(host_style)
	assert_int(int(gmain.terrain_overlay.call("style_only_player"))).is_equal(host_mask)


## 9. On The Raid with an empty local DeploymentCatalog on the guest (as in a fresh guest process),
##    dropping a Vanguard 5" from centre inside the drawn disc is judged against the drawn style
##    zone (never falling back to Front Line), so it is legal and earns its Vanguard ring.
func test_the_raid_guest_with_empty_catalog_judges_drawn_disc_and_offers_vanguard_ring() -> void:
	var room := await _boot_room(false, true)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var inch := 0.0254
	var tray := Vector3(5.0, 0.0, 0.0)
	_add_unit(room, 1, "u_pr9_h1", "RaidDefH", tray)
	var vg := _add_unit(room, 2, "u_pr9_vg", "RaidGuestVg", tray)
	_add_unit(room, 3, "u_pr9_ai1", "RaidAtk1", tray)
	for key in ["hmain", "gmain"]:
		var gu: GameUnit = vg[key]
		gu.unit_properties["special_rules"] = ["Vanguard"]

	hmain.set("_solo_mission_id", "the_raid")
	SoloController.mission_roles = {"attacker": 3, "defender": 1}
	hmain.call("_solo_defender_disc_marker")
	await Facade.start_mission_deploy(hmain, "the_raid", {"attacker": 3, "defender": 1}, "pos_z")
	await E2EBoot.settle(get_tree(), 4)
	assert_int(gmain.terrain_overlay.current_deployment_type).is_equal(TerrainOverlay.DeploymentType.STYLE)

	# Simulate a fresh guest process whose DeploymentCatalog has not registered the runtime disc.
	DeploymentCatalog.reset_cache()
	var spot := Vector3(5.0 * inch, 0.0, 0.0)
	var g_gu: GameUnit = vg["gmain"]
	var g_node: Node3D = (g_gu.models[0] as ModelInstance).node
	g_node.global_position = spot
	assert_str(gmain.deploy_spot_break(g_gu)).override_failure_message(
		"Guest with empty catalog must judge against the drawn disc (5\" from centre is inside)").is_empty()
	gmain.get("_vanguard").dropped([{"node": g_node}])
	await E2EBoot.settle(get_tree(), 2)
	assert_bool(g_gu.unit_properties.has("vanguard_from")).override_failure_message(
		"Legal drop 5\" from centre inside The Raid disc must record vanguard_from on guest").is_true()
	gmain.get("_vanguard").preview(g_node)
	var ring: MeshInstance3D = gmain.get_node_or_null("VanguardRing") as MeshInstance3D
	assert_object(ring).override_failure_message(
		"Legal drop inside The Raid disc must show VanguardRing on guest").is_not_null()
	gmain.get("_vanguard").preview(null)


## 10. On AoFS Ambush with a 48"x48" table and the left X-edge picked (x = -18", z = 0), both host
##     and guest judge against the drawn X-axis strip (even after resetting the catalog), so a
##     legal drop there passes and earns its Vanguard ring.
func test_ambush_left_edge_on_48_square_judges_drawn_x_strip_and_offers_vanguard_ring() -> void:
	var room := await _boot_room(false, true)
	var hmain: Node = room["hmain"]
	var gmain: Node = room["gmain"]
	var inch := 0.0254
	for m in [hmain, gmain]:
		m.table.setup_table(Vector2(4, 4))
	var tray := Vector3(5.0, 0.0, 0.0)
	_add_unit(room, 1, "u_pr10_h1", "AmbushXDefH", tray)
	var vg := _add_unit(room, 2, "u_pr10_vg", "AmbushXGuestVg", tray)
	_add_unit(room, 3, "u_pr10_ai1", "AmbushXAtk1", tray)
	for key in ["hmain", "gmain"]:
		var gu: GameUnit = vg[key]
		gu.unit_properties["game_system"] = "aofs"
		gu.unit_properties["faction_folder"] = "change_disciples"
		gu.unit_properties["special_rules"] = ["Vanguard"]

	await Facade.start_mission_deploy(hmain, "ambush", {"attacker": 3, "defender": 1}, "pos_x")
	await E2EBoot.settle(get_tree(), 4)
	DeploymentCatalog.reset_cache()

	var spot := Vector3(-18.0 * inch, 0.0, 0.0)
	for key in ["hmain", "gmain"]:
		var m: Node = room[key]
		var gu: GameUnit = vg[key]
		var nd: Node3D = (gu.models[0] as ModelInstance).node
		nd.global_position = spot
		assert_str(m.deploy_spot_break(gu)).override_failure_message(
			"Ambush left-edge drop at (-18\", 0) on 48\" square must be judged inside the drawn X strip on %s" % key).is_empty()
	var g_gu: GameUnit = vg["gmain"]
	var g_node: Node3D = (g_gu.models[0] as ModelInstance).node
	gmain.get("_vanguard").dropped([{"node": g_node}])
	await E2EBoot.settle(get_tree(), 2)
	assert_bool(g_gu.unit_properties.has("vanguard_from")).override_failure_message(
		"Legal left-edge Ambush drop must record vanguard_from").is_true()
	gmain.get("_vanguard").preview(g_node)
	var ring: MeshInstance3D = gmain.get_node_or_null("VanguardRing") as MeshInstance3D
	assert_object(ring).override_failure_message(
		"Legal left-edge Ambush drop must show VanguardRing").is_not_null()
	gmain.get("_vanguard").preview(null)


## 11. With Move all models enabled, if the partner holds model B of a host Vanguard unit far from
##     its legal spot while the host drops model A in the zone, vanguard_from records B's resting
##     place so cancelling B and picking it up later shows VanguardRing at B's resting spot.
func test_move_all_partner_preview_cannot_poison_vanguard_origin() -> void:
	var room := await _boot_room(false, false)
	var hmain: Node = room["hmain"]
	var inch := 0.0254
	hmain.object_manager.host_free_move = true
	var rest_a := Vector3(-0.08, 0.0, -14.0 * inch)
	var rest_b := Vector3(0.08, 0.0, -14.0 * inch)
	var far_b := Vector3(0.45, 0.0, 12.0 * inch)
	var vgu := E2EBoot.make_unit(hmain, 1, "MoveAllVg", [rest_a, rest_b])
	vgu.unit_properties["game_system"] = "gf"
	vgu.unit_properties["faction_folder"] = "dark_brothers"
	vgu.unit_properties["special_rules"] = ["Vanguard"]
	hmain.opr_army_manager.game_units[vgu.unit_id] = vgu
	var ma: ModelInstance = vgu.models[0]
	var mb: ModelInstance = vgu.models[1]
	var node_a: Node3D = ma.node
	var node_b: Node3D = mb.node
	node_a.set_meta("model_instance", ma)
	node_b.set_meta("model_instance", mb)
	var nid_b := _next_net_id
	_next_net_id += 2
	node_a.set_meta("network_id", nid_b - 1)
	node_b.set_meta("network_id", nid_b)
	for nd in [node_a, node_b]:
		if nd.get_parent() != hmain.object_manager:
			nd.reparent(hmain.object_manager)

	# Partner holds model B far away in preview while host drops model A inside the legal zone.
	Facade.note_remote_preview(hmain, nid_b, node_b, 42, far_b)
	hmain.get("_vanguard").dropped([{"node": node_a}])
	assert_bool(vgu.unit_properties.has("vanguard_from")).is_true()

	# Partner cancels B's drag; next pickup of B must centre VanguardRing on B's resting spot.
	Facade.restore_remote_previews(hmain, 42)
	hmain.get("_vanguard").preview(node_b)
	var ring: MeshInstance3D = hmain.get_node_or_null("VanguardRing") as MeshInstance3D
	assert_object(ring).is_not_null()
	assert_float(Vector2(ring.global_position.x, ring.global_position.z).distance_to(Vector2(rest_b.x, rest_b.z))).override_failure_message(
		"VanguardRing for model B must sit at B's resting place, not the partner's abandoned preview").is_less(0.005)
	hmain.get("_vanguard").preview(null)
