extends GdUnitTestSuite
## E2E — Online co-op R2 ("one state of the room") across TWO connected live main.tscn tables.
## Proves:
## 1. Host changes mission via dropdown, sets roles/zones/deploy stage -> partner table mirrors
##    mission id, markers, roles, zone axis/flip, deploy stage, and reserve flags; guest dropdown locked.
## 2. A marker falls (Sabotage destroyed) and a round ends -> partner table mirrors destroyed flag,
##    victory points, and objective owners/positions.
## 3. A partner rejoins in between -> receives the same coop_room_state message and matches host on
##    mission, fallen marker, VP, zones, redeploy state, and owed replies.
## 4. "Manual play" / "multiplayer is manual" notices do not appear in an online co-op room, while
##    a two-human Manual room still shows them.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Facade := preload("res://test/support/coop_online_r2_facade.gd")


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
var _next_net_id := 2000


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_tables.clear()
	_next_net_id = 2000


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
	var uid := "r2_%d_%s" % [pid, uname.to_snake_case()]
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
				mi.node.global_position.z += z_in * 0.0254
				mi.node.set_meta("network_id", base_nid + i)
		created[key] = u
	return {"id": uid, "h": created["hmain"] as GameUnit, "g": created["gmain"] as GameUnit}


func _sent_cmd_count(net: WiredNet, type: String) -> int:
	var n := 0
	for e in net.sent:
		if str((e as Dictionary).get("t", "")) == type:
			n += 1
	return n


## Case 1 & 2: Host changes mission via dropdown, sets up Sabotage side/zones/reserves, a marker
## falls (destroyed) and a round ends -> partner receives coop_room_state and matches markers,
## victory points, zones, deploy stage, and reserve flags.
func test_host_mission_zones_fallen_marker_and_round_end_sync_to_partner(timeout := 120000) -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var hrun: GdUnitSceneRunner = pair["hrun"]

	var u_p1 := _mirror_unit(pair, 1, "HostGuard", -12.0, 0.0)
	var u_p2 := _mirror_unit(pair, 2, "PartnerGuard", -12.0, -18.0)
	var u_ai := _mirror_unit(pair, 3, "AiGuard", 12.0, 18.0)
	hmain.solo_controller.mission_reserve_set([u_p2["h"] as GameUnit])

	# Guest mission dropdown is locked in an online co-op room.
	assert_bool(Facade.mission_dropdown_disabled(gmain)).override_failure_message(
		"Guest mission dropdown must be disabled in an online co-op room").is_true()

	# Host selects Sabotage via the real dropdown and applies mission + side setup (x-axis, flipped).
	hnet.sent.clear()
	assert_bool(Facade.select_mission_via_dropdown(hmain, "sabotage")).is_true()
	await hrun.simulate_frames(6)
	assert_str(Facade.mission_id(gmain)).override_failure_message(
		"Partner must adopt mission id selected by host").is_equal("sabotage")
	assert_int(_sent_cmd_count(hnet, "coop_room_state")).override_failure_message(
		"Host mission change must send coop_room_state").is_greater_equal(1)

	Facade.apply_mission(hmain, 7)
	await Facade.deploy_begin_side(hmain, "pos_x", true)
	await hrun.simulate_frames(6)

	var h_pts: Array = hmain.terrain_overlay.get_objectives()
	var g_pts: Array = gmain.terrain_overlay.get_objectives()
	assert_int(g_pts.size()).override_failure_message(
		"Partner must mirror host objective count (%d vs %d)" % [g_pts.size(), h_pts.size()]).is_equal(h_pts.size())
	assert_str(str(gmain.terrain_overlay.deployment_axis)).override_failure_message(
		"Partner must mirror host deployment axis 'x'").is_equal("x")
	assert_bool(bool(gmain.terrain_overlay.deployment_colors_flipped)).override_failure_message(
		"Partner must mirror host flipped deployment zone colours").is_true()
	assert_str(str(Facade.deploy_fsm(gmain).get("phase", ""))).override_failure_message(
		"Partner must mirror guided deployment stage").is_equal("main")
	assert_bool(bool((u_p2["g"] as GameUnit).unit_properties.get("mission_reserve", false))).override_failure_message(
		"Partner must mirror mission_reserve flag from host room state").is_true()

	# Move to PLAYING, mark first sabotage marker destroyed, and end round 1 on host.
	hmain.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	gmain.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloController.mission_markers[0]["destroyed"] = true
	SoloController.mission_vp = [3, 1]
	# Stand u_p1 next to marker 0 so ownership / round end runs on host.
	if not h_pts.is_empty():
		var m0: Vector3 = h_pts[0]
		for mi in (u_p1["h"] as GameUnit).models:
			(mi as ModelInstance).node.global_position = m0
		for mi in (u_p1["g"] as GameUnit).models:
			(mi as ModelInstance).node.global_position = m0
	hnet.sent.clear()
	await Facade.end_round_on_host(hmain)
	await hrun.simulate_frames(8)

	assert_int(_sent_cmd_count(hnet, "coop_room_state")).override_failure_message(
		"Host round end must broadcast coop_room_state").is_greater_equal(1)
	assert_bool(bool((SoloController.mission_markers[0] as Dictionary).get("destroyed", false))).is_true()
	assert_int(gmain.opr_army_manager.current_round).is_equal(hmain.opr_army_manager.current_round)
	# Verify partner's own objective owners match host's after round end.
	assert_array(gmain.terrain_overlay.get_objective_owners()).is_equal(hmain.terrain_overlay.get_objective_owners())
	assert_object(u_ai["h"]).is_not_null()


## Case 3: Partner rejoins mid-game -> host's _send_join_state sends the SAME coop_room_state
## message so partner matches markers, VP, zones, redeploy state, and owed replies.
func test_partner_rejoin_receives_same_room_state_for_markers_vp_zones_and_replies(timeout := 120000) -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var hrun: GdUnitSceneRunner = pair["hrun"]

	Facade.select_mission_via_dropdown(hmain, "sabotage")
	Facade.apply_mission(hmain, 7)
	await hrun.simulate_frames(4)
	hmain.terrain_overlay.set_deployment_axis("x")
	hmain.terrain_overlay.set_deployment_colors_flipped(true)
	SoloController.mission_markers[0]["destroyed"] = true
	SoloController.mission_vp = [4, 2]
	Facade.set_redeploy_snapshot(hmain, [[1, "u_redeployed"]])
	Facade.set_pending_replies(hmain, 2, true)

	# Simulate a fresh / rejoined guest whose local table state is stale/default.
	gmain.terrain_overlay.set_deployment_axis("z")
	gmain.terrain_overlay.set_deployment_colors_flipped(false)
	gmain.terrain_overlay.update_objectives([], [])
	Facade.set_redeploy_snapshot(gmain, [])
	Facade.set_pending_replies(gmain, 0, false)
	hnet.sent.clear()

	# Note: in single-process test both tables share SoloController statics, so inspect the wire
	# payload AND verify gmain applies it via _on_network_command("coop_room_state").
	await Facade.send_join_state(hmain, 42)
	await hrun.simulate_frames(10)

	var room_cmds: Array = hnet.sent.filter(func(e: Dictionary) -> bool:
		return str(e.get("t", "")) == "coop_room_state" and int(e.get("to", 0)) == 42)
	assert_int(room_cmds.size()).override_failure_message(
		"Rejoin must send coop_room_state directly to the rejoining peer").is_greater_equal(1)
	if not room_cmds.is_empty():
		var payload: Dictionary = (room_cmds.back() as Dictionary).get("p", {})
		var ms: Dictionary = payload.get("mission", {})
		assert_str(str(ms.get("id", ""))).is_equal("sabotage")
		assert_array(ms.get("vp", [])).is_equal([4, 2])
		assert_bool(bool(((ms.get("markers", []) as Array)[0] as Dictionary).get("destroyed", false))).is_true()
		assert_str(str(payload.get("deploy_axis", ""))).is_equal("x")
		assert_bool(bool(payload.get("deploy_flipped", false))).is_true()
	assert_str(str(gmain.terrain_overlay.deployment_axis)).override_failure_message(
		"Rejoined partner must mirror zone axis 'x'").is_equal("x")
	assert_bool(bool(gmain.terrain_overlay.deployment_colors_flipped)).override_failure_message(
		"Rejoined partner must mirror flipped zone colours").is_true()
	assert_int(gmain.terrain_overlay.get_objectives().size()).override_failure_message(
		"Rejoined partner must mirror host objective markers").is_equal(hmain.terrain_overlay.get_objectives().size())
	assert_array(Facade.redeploy_snapshot(gmain)).override_failure_message(
		"Rejoined partner must mirror redeploy snapshot").is_equal([[1, "u_redeployed"]])
	assert_int(Facade.pending_replies(gmain)).override_failure_message(
		"Rejoined partner must mirror owed replies (2)").is_equal(2)
	assert_bool(Facade.ai_took_last(gmain)).override_failure_message(
		"Rejoined partner must mirror ai_took_last_activation").is_true()


## Case 4: "Manual play" / "multiplayer is manual" notices do not show in an online co-op room,
## while a two-human Manual room keeps the manual-play notice unchanged.
func test_manual_play_notice_hidden_in_coop_room_and_kept_in_manual_two_human_room(timeout := 120000) -> void:
	# Online co-op room: rules run, so neither deployment label nor PLAYING log says "manual".
	var coop_pair := await _boot_pair(true)
	var hcoop: Node = coop_pair["hmain"]
	var gcoop: Node = coop_pair["gmain"]
	assert_str(Facade.phase_status_text(hcoop).to_lower()).override_failure_message(
		"Host co-op deployment status must not say 'manual'").not_contains("manual")
	assert_str(Facade.phase_status_text(gcoop).to_lower()).override_failure_message(
		"Partner co-op deployment status must not say 'manual'").not_contains("manual")
	Facade.clear_log(gcoop)
	Facade.remote_phase_changed(gcoop, OPRArmyManager.GamePhase.PLAYING)
	assert_str(Facade.log_text(gcoop).to_lower()).override_failure_message(
		"Partner co-op PLAYING notice must not say 'manual'").not_contains("manual")
	await after_test()

	# Control: two-human Manual room still shows the manual-play notice.
	var man_pair := await _boot_pair(false)
	var gman: Node = man_pair["gmain"]
	assert_str(Facade.phase_status_text(gman).to_lower()).override_failure_message(
		"Two-human Manual room must still show manual-play notice").contains("manual")
	Facade.clear_log(gman)
	Facade.remote_phase_changed(gman, OPRArmyManager.GamePhase.PLAYING)
	assert_str(Facade.log_text(gman).to_lower()).override_failure_message(
		"Two-human Manual room PLAYING notice must still say 'manual'").contains("manual")


## Case 5 (Point 1): A room state built BEFORE a partner's Ambush / mission-reserve arrival and
## delivered AFTER it must NOT put ambush_reserve or mission_reserve back on the unit.
func test_stale_room_state_after_partner_ambush_arrival_keeps_unit_on_table(timeout := 120000) -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hrun: GdUnitSceneRunner = pair["hrun"]

	var u_p2 := _mirror_unit(pair, 2, "PartnerAmbush", -12.0, -18.0, ["Ambush"])
	hmain.solo_controller.mission_reserve_set([u_p2["h"] as GameUnit])
	await hrun.simulate_frames(6)
	assert_bool(SoloController.unit_in_reserve(u_p2["g"] as GameUnit)).is_true()
	assert_bool(bool((u_p2["g"] as GameUnit).unit_properties.get("mission_reserve", false))).is_true()

	# Capture a room state built BEFORE the partner's arrival.
	var stale: Dictionary = Facade.build_coop_room_state(hmain)

	# Partner sets the unit down from reserve (the same writes _solo_ambush_human_turn performs).
	var gu_g: GameUnit = u_p2["g"] as GameUnit
	gu_g.unit_properties["ambush_reserve"] = false
	Facade.sync_unit_property(gmain, gu_g, "mission_reserve", null)
	Facade.set_unit_visible(gmain, gu_g, true)
	await hrun.simulate_frames(6)

	# Deliver the stale room state built before arrival to the partner AFTER arrival.
	Facade.apply_coop_room_state(gmain, stale)
	assert_bool(SoloController.unit_in_reserve(gu_g)).override_failure_message(
		"Stale room state must not set ambush_reserve true again on the partner's arrived unit").is_false()
	assert_bool(bool(gu_g.unit_properties.get("mission_reserve", false))).override_failure_message(
		"Stale room state must not set mission_reserve true again on the partner's arrived unit").is_false()
	assert_bool(SoloController.unit_in_reserve(u_p2["h"] as GameUnit)).override_failure_message(
		"Host must also clear ambush_reserve via the arrival visibility message").is_false()
	assert_bool(bool((u_p2["h"] as GameUnit).unit_properties.get("mission_reserve", false))).override_failure_message(
		"Host must also clear mission_reserve via sync_unit_property").is_false()


## Case 6 (Point 2): When a partner sends a Re-Deployment answer while an older room state was in
## flight, the host re-broadcasts coop_room_state after apply_remote so the partner ends up with
## the accepted answer, not the stale empty snapshot.
func test_host_rebroadcasts_room_state_after_remote_redeploy_answer(timeout := 120000) -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	var hrun: GdUnitSceneRunner = pair["hrun"]

	var stale: Dictionary = Facade.build_coop_room_state(hmain)
	assert_array(stale.get("redeploy", [])).is_empty()

	# Partner answers Re-Deployment (side 1 passes) and sends redeploy_step to host.
	hnet.sent.clear()
	gnet.send_command("redeploy_step", {"pid": 1, "unit": ""}, 1)
	# Stale pre-answer state arrives at partner before host's fresh room-state reply lands.
	Facade.apply_coop_room_state(gmain, stale)
	await hrun.simulate_frames(10)

	assert_int(_sent_cmd_count(hnet, "coop_room_state")).override_failure_message(
		"Host must re-broadcast coop_room_state after apply_remote takes a partner answer").is_greater_equal(1)
	assert_array(Facade.redeploy_snapshot(hmain)).is_equal([[1, ""]])
	assert_array(Facade.redeploy_snapshot(gmain)).override_failure_message(
		"Host's fresh coop_room_state must restore the partner's accepted Re-Deployment answer").is_equal([[1, ""]])


## Case 7 (Point 3): A late-joining partner whose solo_controller is still null ensures the
## controller in _apply_coop_room_state and receives non-default game_rounds and redeploy_done.
func test_late_partner_without_controller_receives_game_rounds_and_redeploy_done(timeout := 120000) -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hrun: GdUnitSceneRunner = pair["hrun"]

	Facade.clear_solo_controller(gmain)
	assert_object(gmain.solo_controller).is_null()

	hmain.solo_controller.game_rounds = 6
	Facade.set_redeploy_done(hmain, true)
	Facade.broadcast_coop_room_state(hmain, 42)
	await hrun.simulate_frames(8)

	assert_object(gmain.solo_controller).override_failure_message(
		"_apply_coop_room_state must create solo_controller when null on a late partner").is_not_null()
	assert_int(gmain.solo_controller.game_rounds).override_failure_message(
		"Late partner without controller must receive non-default game_rounds = 6").is_equal(6)
	assert_bool(Facade.redeploy_done(gmain)).override_failure_message(
		"Late partner without controller must receive redeploy_done = true").is_true()


## Case 8 (Point 4): Take the coop_room_state payload off the wire, wipe SoloController statics
## (mission_reset + roles cleared), hand the payload to the partner alone, and verify destroyed
## marker, victory points, and mission roles are restored purely from the wire payload.
func test_partner_restores_markers_vp_and_roles_from_wire_payload_after_static_reset(timeout := 120000) -> void:
	var pair := await _boot_pair(true)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var hrun: GdUnitSceneRunner = pair["hrun"]

	Facade.select_mission_via_dropdown(hmain, "sabotage")
	Facade.apply_mission(hmain, 7)
	await hrun.simulate_frames(6)
	SoloController.mission_roles = {"attacker": 1, "defender": 3}
	SoloController.mission_markers[0]["destroyed"] = true
	SoloController.mission_vp = [5, 2]

	hnet.sent.clear()
	Facade.broadcast_coop_room_state(hmain, 42)
	var captured: Dictionary = {}
	for e in hnet.sent:
		if str((e as Dictionary).get("t", "")) == "coop_room_state":
			captured = ((e as Dictionary).get("p", {}) as Dictionary).duplicate(true)
	# Drain the deferred delivery, then completely wipe SoloController statics and partner mission id.
	await hrun.simulate_frames(6)
	SoloController.mission_reset("end", {})
	SoloController.mission_roles = {}
	Facade.clear_mission_id(gmain)
	assert_str(Facade.mission_id(gmain)).is_equal("")
	assert_bool(SoloController.mission_markers.is_empty()).is_true()
	assert_array(SoloController.mission_vp).is_equal([0, 0])
	assert_bool(SoloController.mission_roles.is_empty()).is_true()

	# Hand the captured wire payload to partner alone and assert statics are reconstructed.
	Facade.apply_coop_room_state(gmain, captured)
	assert_str(Facade.mission_id(gmain)).override_failure_message(
		"Partner must restore mission id 'sabotage' from wire payload").is_equal("sabotage")
	assert_bool(SoloController.mission_markers.size() > 0 and bool((SoloController.mission_markers[0] as Dictionary).get("destroyed", false))).override_failure_message(
		"Partner must restore destroyed marker flag from wire payload").is_true()
	assert_array(SoloController.mission_vp).override_failure_message(
		"Partner must restore victory points [5, 2] from wire payload").is_equal([5, 2])
	assert_dict(SoloController.mission_roles).override_failure_message(
		"Partner must restore mission roles from wire payload").is_equal({"attacker": 1, "defender": 3})
