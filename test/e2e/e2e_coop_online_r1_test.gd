extends GdUnitTestSuite
## E2E — Online co-op R1 ("who drives") across TWO connected live main.tscn tables through real
## activation, Delayed Action pass, and Coordinate doors.
## Proves:
## 1. Partner ends an activation -> computer answers ONCE, on the host (never on the guest);
##    positions, wounds, and activation marks match on both tables afterwards, in BOTH seat orders
##    (computer on seat 3 and computer on seat 1).
## 2. Partner passes with Delayed Action -> counts the whole human side's remaining units (refused
##    when side 1 is not strictly smaller), passes to the host AI when legal.
## 3. Partner uses Coordinate -> host holds AI behind the receiver until the receiver activates,
##    then computer answers ONCE for the coordinated pair.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Facade := preload("res://test/support/coop_online_r1_facade.gd")


class WiredNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var my_slot := 1
	var my_peer := 1
	var active := true
	var owner_main: Node = null
	var peers_by_id: Dictionary = {}   # peer_id -> WiredNet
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

	func sync_move_trails(_a: int, _b: String, _c: String, _d: int, _e: int, _f: Array) -> void:
		pass


var _tables: Array = []
var _root_before: Array
var _next_net_id := 1000


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_tables.clear()
	_next_net_id = 1000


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


func _boot_coop_pair(ai_seat: int) -> Dictionary:
	var host_seat := 2 if ai_seat == 1 else 1
	var guest_seat := 3 if ai_seat == 1 else 2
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
	hnet.host_seat = host_seat
	hnet.my_slot = host_seat
	hnet.my_peer = 1
	hnet.owner_main = hmain
	hnet.connected_peers = [42]
	hnet.validated_peers = {42: true}
	hnet.peer_to_slot = {1: host_seat, 42: guest_seat}
	hnet.slot_to_peer = {host_seat: 1, guest_seat: 42}
	hnet.army_manager = hmain.opr_army_manager
	hnet.table_number.open_room()
	hnet.table_number.raise()
	gnet.is_host = false
	gnet.host_seat = host_seat
	gnet.my_slot = guest_seat
	gnet.my_peer = 42
	gnet.owner_main = gmain
	gnet.peer_to_slot = {1: host_seat, 42: guest_seat}
	gnet.slot_to_peer = {host_seat: 1, guest_seat: 42}
	gnet.army_manager = gmain.opr_army_manager
	gnet.table_number.take_over(hnet.table_number.wire())
	assert_bool(hnet.table_number.known() and gnet.table_number.known()).is_true()
	hnet.peers_by_id = {1: hnet, 42: gnet}
	gnet.peers_by_id = {1: hnet, 42: gnet}
	Facade.wire_net_signals(hmain, hnet)
	Facade.wire_net_signals(gmain, gnet)
	for entry in [[hmain, hnet], [gmain, gnet]]:
		_play_on(entry[0], entry[1], ai_seat, host_seat)
	_tables.append({"runner": hrun, "main": hmain, "net": hnet, "real_net": hreal})
	_tables.append({"runner": grun, "main": gmain, "net": gnet, "real_net": greal})
	return {
		"hmain": hmain, "gmain": gmain, "hnet": hnet, "gnet": gnet,
		"hrun": hrun, "grun": grun, "host_seat": host_seat, "guest_seat": guest_seat, "ai_seat": ai_seat,
	}


func _play_on(m: Node, n: WiredNet, ai_seat: int, host_seat: int) -> void:
	m.network_manager = n
	m.radial_menu_controller.network_manager = n
	m.object_manager._network_manager = n
	m.solo_coop_table = true
	m.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	m.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.start(m, [ai_seat], host_seat)
	m.solo_controller.network_manager = n
	Facade.set_fast_ai(m, true)
	Facade.set_batch(m, true)
	Facade.set_auto_saves(m, true)


## A second partner on seat 4 joins the pair's room: `_mirror_unit` places its units there too, under "w".
func _add_watcher(pair: Dictionary) -> void:
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	var wrun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var wmain: Node = wrun.scene()
	await wrun.simulate_frames(4)
	var wreal: Node = wmain.network_manager
	var wnet: WiredNet = auto_free(WiredNet.new())
	wnet.is_host = false
	wnet.host_seat = hnet.host_seat
	wnet.my_slot = 4
	wnet.my_peer = 43
	wnet.owner_main = wmain
	wnet.army_manager = wmain.opr_army_manager
	wnet.table_number.take_over(hnet.table_number.wire())
	hnet.connected_peers = [42, 43]
	hnet.validated_peers[43] = true
	for n: WiredNet in [hnet, gnet, wnet]:
		n.peer_to_slot = {1: hnet.my_slot, 42: gnet.my_slot, 43: 4}
		n.slot_to_peer = {hnet.my_slot: 1, gnet.my_slot: 42, 4: 43}
		n.peers_by_id = {1: hnet, 42: gnet, 43: wnet}
	Facade.wire_net_signals(wmain, wnet)
	_play_on(wmain, wnet, pair["ai_seat"], pair["host_seat"])
	_tables.append({"runner": wrun, "main": wmain, "net": wnet, "real_net": wreal})
	pair["wmain"] = wmain
	for t in _tables:   # loading the third scene has put the first table back into the deployment
		t["main"].opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING


## Spawn a mirrored unit on EVERY table with identical unit_id and per-model network_id.
func _mirror_unit(pair: Dictionary, pid: int, uname: String, x_in: float, z_in: float,
		rules: Array = [], weapon: Dictionary = {}, models: int = 3, tough: int = 1,
		faction: String = "battle_brothers") -> Dictionary:
	var uid := "u_%d_%s" % [pid, uname.to_snake_case()]
	var base_nid := _next_net_id
	_next_net_id += models + 2
	var created := {}
	for key in ["hmain", "gmain", "wmain"]:
		if not pair.has(key):
			continue
		var m: Node = pair[key]
		var spec := {
			"player": pid, "name": uname, "models": models, "x_in": x_in, "z_step_in": 1.2,
			"quality": 2, "defense": 6, "tough": tough, "rules": rules,
			"game_system": "gf", "faction_folder": faction,
		}
		var u: GameUnit = ParityTable._make_unit(m, spec, weapon)
		u.unit_properties["cost"] = 150
		m.opr_army_manager.game_units.erase(u.unit_id)
		u.unit_id = uid
		m.opr_army_manager.game_units[uid] = u
		for i in range(u.models.size()):
			var mi := u.models[i] as ModelInstance
			if mi != null and mi.node != null:
				mi.model_index = i
				mi.node.global_position.z += z_in * 0.0254
				if mi.node.get_parent() != m.object_manager:
					mi.node.reparent(m.object_manager)
				mi.node.set_meta("network_id", base_nid + i)
		created[key] = u
	return {"id": uid, "h": created["hmain"] as GameUnit, "g": created["gmain"] as GameUnit, "w": created.get("wmain") as GameUnit}


func _wait_settled(pair: Dictionary, timeout_ms: int = 15000) -> void:
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(6)
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(2)
		if not Facade.ai_busy(pair["hmain"]) and not Facade.ai_busy(pair["gmain"]) \
				and Facade.pending_replies(pair["hmain"]) == 0:
			break
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(6)


func _sent_rpc_count(net: WiredNet, method: String, first_arg: String = "") -> int:
	var n := 0
	for e in net.sent:
		var d := e as Dictionary
		if str(d.get("t", "")) == "rpc" and str(d.get("m", "")) == method:
			var args: Array = d.get("a", [])
			if first_arg.is_empty() or (not args.is_empty() and str(args[0]) == first_arg):
				n += 1
	return n


func _assert_tables_match(pair: Dictionary, units: Array, label: String) -> void:
	for entry in units:
		var hu: GameUnit = entry["h"]
		var gu: GameUnit = entry["g"]
		assert_bool(gu.is_activated).override_failure_message(
			"%s: %s activation mark mismatch (host=%s, guest=%s)" % [label, entry["id"], hu.is_activated, gu.is_activated]
		).is_equal(hu.is_activated)
		assert_int(gu.get_alive_count()).override_failure_message(
			"%s: %s alive count mismatch (host=%d, guest=%d)" % [label, entry["id"], hu.get_alive_count(), gu.get_alive_count()]
		).is_equal(hu.get_alive_count())
		for i in range(hu.models.size()):
			var hm := hu.models[i] as ModelInstance
			var gm := gu.models[i] as ModelInstance
			assert_int(gm.wounds_current).override_failure_message(
				"%s: %s model %d wounds mismatch (host=%d, guest=%d)" % [label, entry["id"], i, hm.wounds_current, gm.wounds_current]
			).is_equal(hm.wounds_current)
			assert_bool(gm.is_alive).override_failure_message(
				"%s: %s model %d alive mismatch" % [label, entry["id"], i]).is_equal(hm.is_alive)
			if hm.is_alive and hm.node != null and gm.node != null:
				assert_float(hm.node.global_position.distance_to(gm.node.global_position)).override_failure_message(
					"%s: %s model %d position diverged (host=%s, guest=%s)" % [
						label, entry["id"], i, hm.node.global_position, gm.node.global_position]
				).is_less(0.02)


func _ai_moved(entries: Array, spawns: Dictionary) -> bool:
	for entry in entries:
		var hu: GameUnit = entry["h"]
		if not hu.is_activated:
			continue
		var origin: Vector3 = spawns[entry["id"]]
		for m in hu.models:
			var mi := m as ModelInstance
			if mi != null and mi.is_alive and mi.node != null and mi.node.global_position.distance_to(origin) > 0.02:
				return true
	return false


func _spawn_pos(entry: Dictionary) -> Vector3:
	return ((entry["h"] as GameUnit).models[0] as ModelInstance).node.global_position


## R1 core case (both seat orders: computer on seat 3 AND computer on seat 1):
## Partner ends an activation via the real radial door -> ONLY the host runs NACHTMAHR once ->
## positions, wounds, activation marks, and turn state match on both tables afterwards.
func test_partner_ends_activation_host_runs_ai_once_and_both_tables_match_in_both_seat_orders(timeout := 120000) -> void:
	for ai_seat: int in [3, 1]:
		var pair := await _boot_coop_pair(ai_seat)
		var host_seat: int = pair["host_seat"]
		var guest_seat: int = pair["guest_seat"]
		var gun := {"name": "Rifle", "range_in": 24, "attacks": 3, "count": 2, "rules": ["AP(1)"]}
		# Keep HostSquad alive through one AI volley (tough=6 -> 18W vs 6 shots) so alternation waits for it.
		var u_host := _mirror_unit(pair, host_seat, "HostSquad_%d" % ai_seat, -18.0, -6.0, [], {}, 3, 6)
		var u_guest := _mirror_unit(pair, guest_seat, "GuestSquad_%d" % ai_seat, -8.0, 0.0, [], {}, 3, 2)
		var u_ai_a := _mirror_unit(pair, ai_seat, "AiAlpha_%d" % ai_seat, 8.0, 0.0, [], gun, 2, 1)
		var u_ai_b := _mirror_unit(pair, ai_seat, "AiBeta_%d" % ai_seat, 16.0, 8.0, [], gun, 2, 1)
		var ai_spawns := {u_ai_a["id"]: _spawn_pos(u_ai_a), u_ai_b["id"]: _spawn_pos(u_ai_b)}
		var hnet: WiredNet = pair["hnet"]
		var gnet: WiredNet = pair["gnet"]
		hnet.sent.clear()
		gnet.sent.clear()

		# Partner ends its unit's activation through the real radial menu on the guest table.
		await Facade.end_activation_via_radial(pair["gmain"], pair["hmain"], u_guest["g"])
		await _wait_settled(pair)

		# Guest must NEVER activate or move the computer's units.
		assert_int(_sent_rpc_count(gnet, "sync_unit_activation", u_ai_a["id"])
				+ _sent_rpc_count(gnet, "sync_unit_activation", u_ai_b["id"])).override_failure_message(
			"AI seat %d: guest must never activate NACHTMAHR locally" % ai_seat).is_equal(0)
		assert_int(_sent_rpc_count(gnet, "move_objects_batch_networked")).override_failure_message(
			"AI seat %d: guest must never broadcast AI moves" % ai_seat).is_equal(0)

		# Host must answer ONCE (exactly one of the two AI units activated, not 0 and not 2).
		var ai_acted_host := int((u_ai_a["h"] as GameUnit).is_activated) + int((u_ai_b["h"] as GameUnit).is_activated)
		assert_int(ai_acted_host).override_failure_message(
			"AI seat %d: host must run NACHTMAHR exactly once after partner ends activation (got %d)" % [ai_seat, ai_acted_host]
		).is_equal(1)
		assert_bool(_ai_moved([u_ai_a, u_ai_b], ai_spawns)).override_failure_message(
			"AI seat %d: the computer unit did not move from its spawn on the host" % ai_seat).is_true()
		assert_int(_sent_rpc_count(hnet, "sync_turn_state")).override_failure_message(
			"AI seat %d: host must broadcast turn state after partner activation + AI reply" % ai_seat).is_greater_equal(1)
		assert_bool(Facade.ai_took_last_activation(pair["gmain"])).override_failure_message(
			"AI seat %d: guest must mirror ai_took_last_activation=true from host" % ai_seat).is_true()
		assert_int(Facade.pending_replies(pair["gmain"])).override_failure_message(
			"AI seat %d: guest pending_replies must mirror host (0)" % ai_seat).is_equal(0)

		_assert_tables_match(pair, [u_host, u_guest, u_ai_a, u_ai_b], "AI seat %d" % ai_seat)
		await after_test()


## R1 Delayed Action: partner passes through solo_begin_pass -> host counts the WHOLE human side's
## remaining units (refuses when side 1 has 2 vs AI's 2; accepts when side 1 has 1 vs AI's 2 and
## runs one AI activation on the host, leaving the partner's unit unactivated on both tables).
func test_partner_delayed_action_counts_whole_side_and_passes_to_host_ai(timeout := 120000) -> void:
	var pair := await _boot_coop_pair(3)
	var u_host := _mirror_unit(pair, 1, "HostGuard", -14.0, -4.0, [], {}, 2, 1)
	var u_passer := _mirror_unit(pair, 2, "GuestPasser", -14.0, 4.0, ["Delayed Action"], {}, 2, 1)
	var u_ai_a := _mirror_unit(pair, 3, "AiOne", 12.0, -4.0, [], {}, 2, 1)
	var u_ai_b := _mirror_unit(pair, 3, "AiTwo", 12.0, 4.0, [], {}, 2, 1)
	var ai_spawns := {u_ai_a["id"]: _spawn_pos(u_ai_a), u_ai_b["id"]: _spawn_pos(u_ai_b)}
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	hnet.sent.clear()
	gnet.sent.clear()

	# Side 1 has 2 units left (P1 + P2) vs AI's 2: pass MUST be refused (not strictly fewer).
	await pair["gmain"].solo_begin_pass(u_passer["g"])
	await _wait_settled(pair)
	var ai_after_refusal := int((u_ai_a["h"] as GameUnit).is_activated) + int((u_ai_b["h"] as GameUnit).is_activated)
	assert_int(ai_after_refusal).override_failure_message(
		"Delayed Action must be refused when side 1 (P1+P2=2) is not strictly smaller than AI (2)").is_equal(0)
	assert_bool(SoloController.delayed_action_used_this_round(u_passer["h"], 1)).is_false()

	# Now P1's unit is already activated -> side 1 has 1 left vs AI's 2: pass is legal.
	(u_host["h"] as GameUnit).activate(1)
	(u_host["g"] as GameUnit).activate(1)
	hnet.sent.clear()
	gnet.sent.clear()

	await pair["gmain"].solo_begin_pass(u_passer["g"])
	await _wait_settled(pair)

	assert_int(_sent_rpc_count(gnet, "sync_unit_activation", u_ai_a["id"])
			+ _sent_rpc_count(gnet, "sync_unit_activation", u_ai_b["id"])).override_failure_message(
		"Guest must never run AI after passing").is_equal(0)
	var ai_after_pass := int((u_ai_a["h"] as GameUnit).is_activated) + int((u_ai_b["h"] as GameUnit).is_activated)
	assert_int(ai_after_pass).override_failure_message(
		"Host must run exactly one AI activation after partner's legal Delayed Action pass").is_equal(1)
	assert_bool(_ai_moved([u_ai_a, u_ai_b], ai_spawns)).override_failure_message(
		"Delayed Action: the computer unit did not move from its spawn on the host").is_true()
	assert_bool((u_passer["h"] as GameUnit).is_activated).is_false()
	assert_bool((u_passer["g"] as GameUnit).is_activated).is_false()
	assert_bool(SoloController.delayed_action_used_this_round(u_passer["h"], 1)).is_true()
	assert_bool(SoloController.delayed_action_used_this_round(u_passer["g"], 1)).is_true()
	assert_int(_sent_rpc_count(hnet, "sync_turn_state")).is_greater_equal(1)
	_assert_tables_match(pair, [u_host, u_passer, u_ai_a, u_ai_b], "Delayed Action")


## R1 Coordinate: partner ends a Coordinate bearer via the real radial door and picks a friendly
## receiver -> host receives coordinate_activation, holds AI behind the receiver until the receiver
## ends its activation, then runs EXACTLY ONE AI activation for the coordinated pair.
func test_partner_coordinate_holds_host_ai_until_receiver_acts_then_ai_answers_once(timeout := 120000) -> void:
	var pair := await _boot_coop_pair(3)
	# Interactive mode on guest so the real radial door opens the Coordinate click prompt.
	Facade.set_batch(pair["gmain"], false)
	var u_host := _mirror_unit(pair, 1, "HostAnchor", -16.0, -8.0, [], {}, 2, 1)
	var u_bearer := _mirror_unit(pair, 2, "GuestBearer", -10.0, 0.0, ["Coordinate"], {}, 2, 1, "human_defense_force")
	var u_recv := _mirror_unit(pair, 2, "GuestReceiver", -10.0, 5.0, [], {}, 2, 1, "human_defense_force")
	var u_ai_a := _mirror_unit(pair, 3, "AiCoordA", 14.0, -4.0, [], {}, 2, 1)
	var u_ai_b := _mirror_unit(pair, 3, "AiCoordB", 14.0, 4.0, [], {}, 2, 1)
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	hnet.sent.clear()
	gnet.sent.clear()

	# Step 1: Partner ends Coordinate bearer -> prompt opens on guest, host does NOT run AI yet.
	await Facade.end_activation_via_radial(pair["gmain"], pair["hmain"], u_bearer["g"])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(6)
	assert_bool(Facade.coordinate_target_open(pair["gmain"])).override_failure_message(
		"Guest must open Coordinate receiver selection before sending bearer activation").is_true()
	assert_int(int((u_ai_a["h"] as GameUnit).is_activated) + int((u_ai_b["h"] as GameUnit).is_activated)).override_failure_message(
		"Host must not run AI while partner is choosing Coordinate receiver").is_equal(0)

	# Step 2: Partner clicks receiver -> host marks bearer, sets Coordinate hold, STILL does not run AI.
	await Facade.click_coordinate_receiver(pair["gmain"], u_recv["g"])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(6)
	assert_bool((u_bearer["h"] as GameUnit).is_activated).override_failure_message(
		"Host must mark partner's Coordinate bearer activated").is_true()
	assert_int(Facade.coordinate_hold_id(pair["hmain"])).override_failure_message(
		"Host must hold AI reply behind partner's Coordinate receiver").is_equal((u_recv["h"] as GameUnit).get_instance_id())
	assert_int(int((u_ai_a["h"] as GameUnit).is_activated) + int((u_ai_b["h"] as GameUnit).is_activated)).override_failure_message(
		"Host AI must wait until partner's Coordinate receiver activates").is_equal(0)

	# Step 3: Partner ends Coordinate receiver -> host releases hold and runs EXACTLY ONE AI reply.
	await Facade.end_activation_via_radial(pair["gmain"], pair["hmain"], u_recv["g"])
	await _wait_settled(pair)
	assert_int(_sent_rpc_count(gnet, "sync_unit_activation", u_ai_a["id"])
			+ _sent_rpc_count(gnet, "sync_unit_activation", u_ai_b["id"])).override_failure_message(
		"Guest must never activate AI during Coordinate follow-up").is_equal(0)
	var ai_acted := int((u_ai_a["h"] as GameUnit).is_activated) + int((u_ai_b["h"] as GameUnit).is_activated)
	assert_int(ai_acted).override_failure_message(
		"Coordinated pair must trigger exactly 1 host AI reply, not 0 or 2 (got %d)" % ai_acted).is_equal(1)
	assert_int(Facade.coordinate_hold_id(pair["hmain"])).is_equal(0)
	_assert_tables_match(pair, [u_host, u_bearer, u_recv, u_ai_a, u_ai_b], "Coordinate")


## R1 Coordinate decline (Esc): partner ends a Coordinate bearer and declines the hand-off ->
## bearer is marked activated once on both tables, hold stays 0, and host AI answers once.
func test_partner_declines_coordinate_marks_bearer_once_and_host_ai_answers_once(timeout := 120000) -> void:
	var pair := await _boot_coop_pair(3)
	Facade.set_batch(pair["gmain"], false)
	var u_host := _mirror_unit(pair, 1, "HostAnchorD", -16.0, -8.0, [], {}, 2, 1)
	var u_bearer := _mirror_unit(pair, 2, "GuestBearerD", -10.0, 0.0, ["Coordinate"], {}, 2, 1, "human_defense_force")
	var u_recv := _mirror_unit(pair, 2, "GuestRecvD", -10.0, 5.0, [], {}, 2, 1, "human_defense_force")
	var u_ai_a := _mirror_unit(pair, 3, "AiDeclA", 14.0, -4.0, [], {}, 2, 1)
	var u_ai_b := _mirror_unit(pair, 3, "AiDeclB", 14.0, 4.0, [], {}, 2, 1)
	var gnet: WiredNet = pair["gnet"]
	pair["hnet"].sent.clear()
	gnet.sent.clear()

	await Facade.end_activation_via_radial(pair["gmain"], pair["hmain"], u_bearer["g"])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(6)
	assert_bool(Facade.coordinate_target_open(pair["gmain"])).is_true()
	assert_int(int((u_ai_a["h"] as GameUnit).is_activated) + int((u_ai_b["h"] as GameUnit).is_activated)).is_equal(0)

	await Facade.decline_coordinate(pair["gmain"], u_bearer["g"])
	await _wait_settled(pair)

	assert_int(_sent_rpc_count(gnet, "sync_unit_activation", u_bearer["id"])).override_failure_message(
		"Declining Coordinate must broadcast bearer activation once").is_equal(1)
	assert_int(_sent_rpc_count(gnet, "sync_unit_activation", u_ai_a["id"])
			+ _sent_rpc_count(gnet, "sync_unit_activation", u_ai_b["id"])).is_equal(0)
	assert_int(Facade.coordinate_hold_id(pair["hmain"])).is_equal(0)
	assert_int(Facade.coordinate_hold_id(pair["gmain"])).is_equal(0)
	var ai_acted := int((u_ai_a["h"] as GameUnit).is_activated) + int((u_ai_b["h"] as GameUnit).is_activated)
	assert_int(ai_acted).override_failure_message(
		"Declined Coordinate must trigger exactly 1 host AI reply (got %d)" % ai_acted).is_equal(1)
	_assert_tables_match(pair, [u_host, u_bearer, u_recv, u_ai_a, u_ai_b], "Coordinate decline")


## R1 busy-AI arrival: partner's End arrives while the host computer is busy (_solo_ai_busy) ->
## host queues exactly 1 owed reply without re-entering the pump, and plays it once when free.
func test_partner_end_while_host_ai_is_busy_owes_and_plays_one_reply(timeout := 120000) -> void:
	var pair := await _boot_coop_pair(3)
	var u_host := _mirror_unit(pair, 1, "HostBusy", -16.0, -6.0, [], {}, 2, 1)
	var u_guest := _mirror_unit(pair, 2, "GuestBusy", -12.0, 2.0, [], {}, 2, 1)
	var u_ai_a := _mirror_unit(pair, 3, "AiBusyA", 14.0, -4.0, [], {}, 2, 1)
	var u_ai_b := _mirror_unit(pair, 3, "AiBusyB", 14.0, 4.0, [], {}, 2, 1)
	var gnet: WiredNet = pair["gnet"]
	pair["hnet"].sent.clear()
	gnet.sent.clear()

	# Partner starts its unit before the computer is busy, then its End arrives while _solo_ai_busy is true.
	await Facade.start_activation_via_radial(pair["gmain"], pair["hmain"], u_guest["g"])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(4)
	Facade.set_ai_busy(pair["hmain"], true)
	await Facade.end_activation_via_radial(pair["gmain"], pair["hmain"], u_guest["g"])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(6)

	assert_int(Facade.pending_replies(pair["hmain"])).override_failure_message(
		"Partner End during _solo_ai_busy must book exactly 1 pending reply").is_equal(1)
	assert_int(int((u_ai_a["h"] as GameUnit).is_activated) + int((u_ai_b["h"] as GameUnit).is_activated)).override_failure_message(
		"Host must not re-enter _solo_pump while _solo_ai_busy is true").is_equal(0)

	# In-flight AI turn finishes -> next pump iteration plays the 1 owed reply and stops.
	Facade.set_ai_busy(pair["hmain"], false)
	await Facade.run_pump(pair["hmain"])
	await _wait_settled(pair)

	var ai_acted := int((u_ai_a["h"] as GameUnit).is_activated) + int((u_ai_b["h"] as GameUnit).is_activated)
	assert_int(ai_acted).override_failure_message(
		"Queued reply from partner End during _solo_ai_busy must play exactly once (got %d)" % ai_acted).is_equal(1)
	assert_int(Facade.pending_replies(pair["hmain"])).is_equal(0)
	assert_int(_sent_rpc_count(gnet, "sync_unit_activation", u_ai_a["id"])
			+ _sent_rpc_count(gnet, "sync_unit_activation", u_ai_b["id"])).is_equal(0)
	_assert_tables_match(pair, [u_host, u_guest, u_ai_a, u_ai_b], "Busy AI arrival")


## R1 point a: partner picks Coordinate receiver, undoes bearer's mark, ends bearer again and picks
## the same receiver -> undoing took back the held reply, so the pair pays ONLY ONE AI answer.
func test_partner_coordinate_undo_and_repick_pays_only_one_ai_reply(timeout := 120000) -> void:
	var pair := await _boot_coop_pair(3)
	Facade.set_batch(pair["gmain"], false)
	var u_host := _mirror_unit(pair, 1, "HostAnchorU", -16.0, -8.0, [], {}, 2, 1)
	var u_bearer := _mirror_unit(pair, 2, "GuestBearerU", -10.0, 0.0, ["Coordinate"], {}, 2, 1, "human_defense_force")
	var u_recv := _mirror_unit(pair, 2, "GuestRecvU", -10.0, 5.0, [], {}, 2, 1, "human_defense_force")
	var u_ai_a := _mirror_unit(pair, 3, "AiUndoA", 14.0, -4.0, [], {}, 2, 1)
	var u_ai_b := _mirror_unit(pair, 3, "AiUndoB", 14.0, 4.0, [], {}, 2, 1)
	var gnet: WiredNet = pair["gnet"]

	# Pick 1: bearer -> receiver (host holds 1 owed reply behind receiver).
	await Facade.end_activation_via_radial(pair["gmain"], pair["hmain"], u_bearer["g"])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(4)
	await Facade.click_coordinate_receiver(pair["gmain"], u_recv["g"])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(6)
	assert_int(Facade.pending_replies(pair["hmain"])).is_equal(1)

	# Undo bearer's mark -> host cancels Coordinate hold and takes back the 1 held reply.
	await Facade.undo_activation_via_radial(pair["gmain"], pair["hmain"], u_bearer["g"])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(6)
	assert_bool((u_bearer["h"] as GameUnit).is_activated).is_false()
	assert_int(Facade.coordinate_hold_id(pair["hmain"])).is_equal(0)
	assert_int(Facade.pending_replies(pair["hmain"])).override_failure_message(
		"Undoing Coordinate bearer must take back the held reply (got %d)" % Facade.pending_replies(pair["hmain"])).is_equal(0)

	# End bearer again and pick the same receiver -> host owes 1 (not 2).
	await Facade.end_activation_via_radial(pair["gmain"], pair["hmain"], u_bearer["g"])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(4)
	await Facade.click_coordinate_receiver(pair["gmain"], u_recv["g"])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(6)
	assert_int(Facade.pending_replies(pair["hmain"])).override_failure_message(
		"Re-picking Coordinate after undo must owe exactly 1 reply, not 2").is_equal(1)

	# Receiver ends -> host runs EXACTLY ONE AI reply.
	await Facade.end_activation_via_radial(pair["gmain"], pair["hmain"], u_recv["g"])
	await _wait_settled(pair)
	var ai_acted := int((u_ai_a["h"] as GameUnit).is_activated) + int((u_ai_b["h"] as GameUnit).is_activated)
	assert_int(ai_acted).override_failure_message(
		"Coordinate pick -> undo -> repick must trigger exactly 1 host AI reply (got %d)" % ai_acted).is_equal(1)
	assert_int(_sent_rpc_count(gnet, "sync_unit_activation", u_ai_a["id"])
			+ _sent_rpc_count(gnet, "sync_unit_activation", u_ai_b["id"])).is_equal(0)
	_assert_tables_match(pair, [u_host, u_bearer, u_recv, u_ai_a, u_ai_b], "Coordinate undo+repick")


## The chooser takes the bearer's activation back before the chosen unit begins: the mark on that unit is gone at all three tables,
## also at the partner's who took no part in the choice.
func test_a_hand_off_taken_back_leaves_no_mark_at_a_third_table(chooser: String, test_parameters := [["g"], ["h"]]) -> void:
	var pair := await _boot_coop_pair(3)
	await _add_watcher(pair)
	var acting: Node = pair[chooser + "main"]
	var other: Node = pair["gmain" if chooser == "h" else "hmain"]
	Facade.set_batch(acting, false)
	var seat := int(pair["guest_seat" if chooser == "g" else "host_seat"])
	var u_bearer := _mirror_unit(pair, seat, "BearerW", -10.0, 0.0, ["Coordinate"], {}, 2, 1, "human_defense_force")
	var u_recv := _mirror_unit(pair, seat, "RecvW", -10.0, 5.0, [], {}, 2, 1, "human_defense_force")
	_mirror_unit(pair, 3, "AiW", 14.0, -4.0, [], {}, 2, 1)
	await Facade.end_activation_via_radial(acting, other, u_bearer[chooser])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(4)
	await Facade.click_coordinate_receiver(acting, u_recv[chooser])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(6)
	for at: String in ["h", "g", "w"]:
		assert_bool((u_recv[at] as GameUnit).was_activated_via_coordinate()).override_failure_message("fixture: no mark at " + at).is_true()
		assert_bool((u_bearer[at] as GameUnit).is_activated).override_failure_message("fixture: the bearer is fresh at " + at).is_true()

	await Facade.undo_activation_via_radial(acting, other, u_bearer[chooser])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(6)
	for at: String in ["h", "g", "w"]:
		assert_bool((u_bearer[at] as GameUnit).is_activated).override_failure_message("the bearer is still spent at " + at).is_false()
		assert_bool((u_recv[at] as GameUnit).was_activated_via_coordinate()).override_failure_message("the mark stays at " + at).is_false()


## R1 point b: after partner's Coordinate pick (before receiver starts), host has called
## CoreActivation.forget_end for the bearer and a save on the host holds the bearer spent.
func test_partner_coordinate_forgets_start_and_host_save_holds_spent_bearer(timeout := 120000) -> void:
	var pair := await _boot_coop_pair(3)
	Facade.set_batch(pair["gmain"], false)
	var _u_host := _mirror_unit(pair, 1, "HostAnchorS", -16.0, -8.0, [], {}, 2, 1)
	var u_bearer := _mirror_unit(pair, 2, "GuestBearerS", -10.0, 0.0, ["Coordinate"], {}, 2, 1, "human_defense_force")
	var u_recv := _mirror_unit(pair, 2, "GuestRecvS", -10.0, 5.0, [], {}, 2, 1, "human_defense_force")
	var _u_ai := _mirror_unit(pair, 3, "AiSaveA", 14.0, -4.0, [], {}, 2, 1)

	await Facade.end_activation_via_radial(pair["gmain"], pair["hmain"], u_bearer["g"])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(4)
	await Facade.click_coordinate_receiver(pair["gmain"], u_recv["g"])
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(6)

	assert_bool(CoreActivation.told_start(2).is_empty()).override_failure_message(
		"Host must forget bearer's told start on Coordinate pick").is_true()
	var saved := Facade.serialize_state(pair["hmain"])
	var found_spent := false
	for ud in saved.get("game_units", []):
		if str((ud as Dictionary).get("unit_id", "")) == u_bearer["id"]:
			found_spent = bool((ud as Dictionary).get("is_activated", false))
	assert_bool(found_spent).override_failure_message(
		"Host save after Coordinate pick must record bearer as spent (is_activated=true)").is_true()


## R1 point c: a late-joined guest whose solo_controller is still null can still pass Delayed Action
## to the host, which counts the whole human side and runs one AI reply.
func test_late_joined_guest_without_controller_can_pass_delayed_action(timeout := 120000) -> void:
	var pair := await _boot_coop_pair(3)
	var u_host := _mirror_unit(pair, 1, "HostLate", -14.0, -4.0, [], {}, 2, 1)
	var u_passer := _mirror_unit(pair, 2, "GuestLatePass", -14.0, 4.0, ["Delayed Action"], {}, 2, 1)
	var u_ai_a := _mirror_unit(pair, 3, "AiLateA", 12.0, -4.0, [], {}, 2, 1)
	var u_ai_b := _mirror_unit(pair, 3, "AiLateB", 12.0, 4.0, [], {}, 2, 1)
	var ai_spawns := {u_ai_a["id"]: _spawn_pos(u_ai_a), u_ai_b["id"]: _spawn_pos(u_ai_b)}
	(u_host["h"] as GameUnit).activate(1)
	(u_host["g"] as GameUnit).activate(1)
	# Simulate a guest that just joined late and has no SoloController yet.
	pair["gmain"].solo_controller = null
	pair["hnet"].sent.clear()
	pair["gnet"].sent.clear()

	await pair["gmain"].solo_begin_pass(u_passer["g"])
	await _wait_settled(pair)

	var ai_acted := int((u_ai_a["h"] as GameUnit).is_activated) + int((u_ai_b["h"] as GameUnit).is_activated)
	assert_int(ai_acted).override_failure_message(
		"Late-joined guest without controller must still pass Delayed Action to host AI (got %d)" % ai_acted).is_equal(1)
	assert_bool(_ai_moved([u_ai_a, u_ai_b], ai_spawns)).override_failure_message(
		"Late guest Delayed Action: the computer unit did not move from its spawn on the host").is_true()
	assert_bool(SoloController.delayed_action_used_this_round(u_passer["h"], 1)).is_true()
	assert_bool(SoloController.delayed_action_used_this_round(u_passer["g"], 1)).is_true()
	_assert_tables_match(pair, [u_host, u_passer, u_ai_a, u_ai_b], "Late guest Delayed Action")


## Partner End with Ambush Re-Deployment: while the card is open on the guest no End goes out and
## the host runs 0 AI turns; answering the card (stay or leave) sends one End to the host (0 guest
## computer activation_ask messages) and the host plays exactly ONE reply of the computer.
func test_guest_end_after_ambush_redeployment_brings_one_host_computer_reply(
		leaves: bool, test_parameters := [[false], [true]]) -> void:
	var pair := await _boot_coop_pair(3)
	Facade.set_batch(pair["gmain"], false)
	var u_host := _mirror_unit(pair, 1, "HostAmbR", -16.0, -8.0, [], {}, 3, 6)
	var u_guest := _mirror_unit(pair, 2, "GuestAmbR", -12.0, 2.0, ["Ambush", "Ambush Re-Deployment"], {}, 2, 1)
	var u_ai_a := _mirror_unit(pair, 3, "AiAmbRA", 12.0, -4.0, [], {}, 2, 1)
	var u_ai_b := _mirror_unit(pair, 3, "AiAmbRB", 12.0, 4.0, [], {}, 2, 1)
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]
	var hrun: GdUnitSceneRunner = pair["hrun"]
	await Facade.start_activation_via_radial(pair["gmain"], pair["hmain"], u_guest["g"])
	await hrun.simulate_frames(4)
	hnet.sent.clear()
	gnet.sent.clear()

	var h_name: String = pair["hmain"].name
	var g_name: String = pair["gmain"].name
	pair["hmain"].name = "_OtherTable"
	pair["gmain"].name = "Main"
	pair["gmain"].radial_menu_controller.card_end_activation(u_guest["g"])
	await hrun.simulate_frames(10)
	var card: PromptCard = null
	for c in pair["gmain"].get_children():
		if c is PromptCard and (c as PromptCard).title == "Ambush Re-Deployment":
			card = c
	assert_object(card).override_failure_message("Ambush Re-Deployment card must open on guest").is_not_null()
	if card == null:
		pair["gmain"].name = g_name
		pair["hmain"].name = h_name
		return
	assert_int(_sent_rpc_count(gnet, "sync_unit_activation")).override_failure_message(
		"Guest must hold End until Ambush Re-Deployment card is answered").is_equal(0)
	assert_int(int((u_ai_a["h"] as GameUnit).is_activated) + int((u_ai_b["h"] as GameUnit).is_activated)).is_equal(0)

	card.resolve(leaves)
	await hrun.simulate_frames(4)
	pair["gmain"].name = g_name
	pair["hmain"].name = h_name
	await _wait_settled(pair)
	assert_int(_sent_rpc_count(gnet, "sync_unit_activation", u_guest["id"])).is_equal(1)
	var guest_ai_asks := gnet.sent.filter(func(e: Dictionary) -> bool:
		return str(e.get("t", "")) == "activation_ask" and str((e.get("p", {}) as Dictionary).get("unit", "x")).is_empty())
	assert_int(guest_ai_asks.size()).override_failure_message("the host drives the computer").is_equal(0)
	var ai_acted := int((u_ai_a["h"] as GameUnit).is_activated) + int((u_ai_b["h"] as GameUnit).is_activated)
	assert_int(ai_acted).override_failure_message(
		"Host must run exactly ONE computer reply after guest answers Ambush Re-Deployment (leaves=%s, got %d)" % [str(leaves), ai_acted]).is_equal(1)
	assert_bool(SoloController.unit_in_reserve(u_guest["h"])).is_equal(leaves)
	assert_bool(SoloController.unit_in_reserve(u_guest["g"])).is_equal(leaves)
	_assert_tables_match(pair, [u_host, u_guest, u_ai_a, u_ai_b], "Ambush Re-Deployment leaves=%s" % str(leaves))


## The partner's link is gone while the computer's unit moves, and comes back before its first step is shown, or half way. What was sent of the move went by, so
## the table the partner is given must have the unit where it goes: now, when it has arrived, and in the next round.
func test_a_partner_back_in_the_middle_of_the_computers_walk_sees_where_it_goes(half_way: bool, test_parameters := [[false], [true]]) -> void:
	var pair := await _boot_coop_pair(3)
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var last := _mirror_unit(pair, 1, "HostLast", -14.0, -4.0)
	var walker := _mirror_unit(pair, 3, "Walker", 12.0, -4.0, [], {"name": "Blade", "range_in": 0, "attacks": 1, "count": 3, "rules": []})
	for row: Dictionary in [last, walker]:   # as the import leaves them, so that a full table holds their figures
		for u: GameUnit in [row["h"], row["g"]]:
			for m: ModelInstance in u.models:
				m.node.set_meta("game_unit", u)
				m.node.set_meta("model_index", m.model_index)
				m.node.set_meta("player_id", int(u.unit_properties["player_id"]))
				m.node.add_to_group("selectable")
				m.node.add_to_group("opr_unit")
	(last["h"] as GameUnit).activate(1)
	(last["g"] as GameUnit).activate(1)
	var figure: Node3D = (walker["h"] as GameUnit).models[0].node
	var start := figure.global_position
	Facade.set_batch(hmain, false)
	Facade.set_fast_ai(hmain, false)
	hnet.peers_by_id.erase(42)
	var over: Array = []
	(func() -> void: over.append(await SoloHarness.activate_one_ai(hmain))).call()
	var until := Time.get_ticks_msec() + 20000
	var on_its_way := func() -> bool:
		var legs: Array = hmain.solo_controller.last_move_paths.filter(func(e: Dictionary) -> bool: return e["model"].node == figure)
		return not legs.is_empty() and figure.global_position.distance_to(legs[0]["end"]) > 0.05 and (figure.global_position.distance_to(start) > 0.01) == half_way
	while not on_its_way.call() and over.is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_array(over).override_failure_message("fixture: the walk is over").is_empty()
	assert_bool(on_its_way.call()).override_failure_message("fixture: it does not walk").is_true()
	hnet.peers_by_id[42] = pair["gnet"]
	preload("res://test/support/army_import_flow.gd").send_state(hmain, 42)
	while (over.is_empty() or gmain.save_manager.is_restore_in_flight()) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	await _wait_settled(pair)
	assert_float(start.distance_to(figure.global_position)).override_failure_message("fixture: it went nowhere").is_greater(0.05)
	for row: Dictionary in [last, walker]:   # the partner's units are built anew
		row["g"] = gmain.opr_army_manager.get_game_unit_by_id(row["id"])
		assert_object(row["g"]).override_failure_message("fixture: %s was not built at the partner's table" % row["id"]).is_not_null()
		if row["g"] == null:
			return
	_assert_tables_match(pair, [last, walker], "after the walk")
	assert_bool(Facade.press_next_round(hmain)).is_true()
	while gmain.opr_army_manager.current_round < 2 and Time.get_ticks_msec() < until + 10000:
		await get_tree().process_frame
	assert_int(gmain.opr_army_manager.current_round).is_equal(2)
	_assert_tables_match(pair, [last, walker], "in round two")


## The guest's unit with Reinforcement, with its army profile (the copy is built from it), on both tables. Shaken by the last
## activation, the host's: its player has the question on their own screen when this returns.
func _partner_is_asked(pair: Dictionary, last: Dictionary) -> PromptCard:
	for key: String in ["h", "g"]:
		var m: Node = pair[key + "main"]
		var src := OPRApiClient.OPRUnit.new()
		src.name = "Carrier"
		src.size = 3
		src.quality = 4
		src.defense = 4
		src.base_size_round = 25
		src.game_system = "gf"
		src.special_rules.assign(["Tough(1)", "Reinforcement"])
		var u: GameUnit = m.opr_army_manager.create_runtime_unit({"opr_unit": src, "faction_folder": "ratmen_clans"}, pair["guest_seat"],
			range(3).map(func(i: int) -> Vector3: return Vector3((-8.0 + 1.2 * i) * 0.0254, 0.0, 0.0)), "spawn")
		m.opr_army_manager.game_units.erase(u.unit_id)
		u.unit_id = "u_carrier"
		m.opr_army_manager.game_units[u.unit_id] = u
		for i in u.models.size():
			(u.models[i] as ModelInstance).node.set_meta("network_id", 5000 + i)
		u.is_activated = true
		u.is_shaken = true
	SoloHarness.instant(pair["gmain"], false)   # the headless batch asks nobody
	Facade.end_activation_via_radial(pair["hmain"], pair["gmain"], last["h"])
	var until := Time.get_ticks_msec() + 10000
	while _question(pair["gmain"]) == null and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	return _question(pair["gmain"])


func _question(m: Node) -> PromptCard:
	for c in m.find_children("*", "CanvasLayer", true, false):
		if c is PromptCard and c.title == "Reinforcement" and not c.is_queued_for_deletion():
			return c
	return null


func _copies_of(m: Node) -> int:
	return m.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return str(u.unit_properties.get("origin", "")) == "reinforcement").size()


## The partner decides about a copy at the round's end and the host presses Next Round: the round waits, the copy comes.
func test_next_round_waits_for_a_partners_question(timeout := 120000) -> void:
	var pair := await _boot_coop_pair(3)
	var last := _mirror_unit(pair, 1, "HostLast", -16.0, -6.0)
	var foe := _mirror_unit(pair, 3, "Foe", 14.0, 4.0)
	(foe["h"] as GameUnit).is_activated = true
	(foe["g"] as GameUnit).is_activated = true
	var card := await _partner_is_asked(pair, last)
	assert_object(card).override_failure_message("fixture: the partner is not asked").is_not_null()
	if card == null:
		return
	assert_bool(Facade.press_next_round(pair["hmain"])).override_failure_message("the host may press Next Round").is_false()
	await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(20)
	assert_int(pair["hmain"].opr_army_manager.current_round).override_failure_message("the round closed under the question").is_equal(1)
	assert_object(_question(pair["gmain"])).is_not_null()
	SoloHarness.instant(pair["gmain"])   # the copy is placed without a click
	card.resolve(true)
	var until := Time.get_ticks_msec() + 15000
	while _copies_of(pair["hmain"]) == 0 and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_int(pair["hmain"].opr_army_manager.current_round).is_equal(2)
	assert_int(pair["gmain"].opr_army_manager.current_round).is_equal(2)
	assert_int(_copies_of(pair["hmain"])).override_failure_message("the copy is lost").is_equal(1)


## A mark is taken back at the host while the partner decides. The host's own unit may act again, the computer's acts again at once,
## both in the same round.
func test_a_mark_taken_back_under_a_partners_question_keeps_the_round(whose: String, test_parameters := [["player"], ["computer"]]) -> void:
	var pair := await _boot_coop_pair(3)
	var last := _mirror_unit(pair, 1, "HostLast", -16.0, -6.0)
	var foe := _mirror_unit(pair, 3, "Foe", 14.0, 4.0)
	(foe["h"] as GameUnit).is_activated = true
	(foe["g"] as GameUnit).is_activated = true
	var card := await _partner_is_asked(pair, last)
	assert_object(card).override_failure_message("fixture: the partner is not asked").is_not_null()
	if card == null:
		return
	var played: Array = []
	pair["hmain"].solo_activation_done = func(_done: Variant) -> void: played.append(pair["hmain"].opr_army_manager.current_round)
	var unit: GameUnit = last["h"] if whose == "player" else foe["h"]
	pair["hmain"].radial_menu_controller.card_toggle_activation(unit)
	assert_bool(unit.is_activated).override_failure_message("fixture: the mark stays").is_false()
	card.resolve(false)
	if whose == "computer":   # it acts, and the round is about to end once more
		var until := Time.get_ticks_msec() + 15000
		while (played.is_empty() or _question(pair["gmain"]) == null) and Time.get_ticks_msec() < until:
			await get_tree().process_frame
		assert_array(played).override_failure_message("the computer's unit does not act in this round").is_equal([1])
		assert_object(_question(pair["gmain"])).override_failure_message("a new closing asks anew").is_not_null()
	else:
		await (pair["hrun"] as GdUnitSceneRunner).simulate_frames(60)
		assert_array(played).is_empty()
	assert_int(pair["hmain"].opr_army_manager.current_round).override_failure_message("the round closes over a unit that may act").is_equal(1)
	assert_int(pair["gmain"].opr_army_manager.current_round).is_equal(1)
