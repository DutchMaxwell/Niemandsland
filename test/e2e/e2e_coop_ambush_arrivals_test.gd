extends GdUnitTestSuite
## E2E proof for Piece 2c: Ambush arrivals for two human partners against NACHTMAHR on seat 3.
## Covers: partner's reserve asked at partner's table (checked against AI P3, not P1),
## alternation with NACHTMAHR (one unit per team turn), last human placer asked second next time,
## away partner keeping reserves intact until returning in a later round, and NACHTMAHR respecting
## newly landed partner units.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const WayIn := preload("res://test/support/coop_wayin_facade.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const AmbushFacade := preload("res://test/support/coop_ambush_facade.gd")
const INCH := 0.0254


class WiredAmbushNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var my_slot := 1
	var my_peer := 1
	var active := true
	var peers_by_id: Dictionary = {}   # peer_id -> WiredAmbushNet
	var main_by_peer: Dictionary = {}  # peer_id -> Main
	var on_command_sent: Callable = Callable()
	var under_way := ""   # messages of this type leave here and have not arrived yet

	func is_multiplayer_active() -> bool:
		return active

	func _validate_rpc_ready(_context: String = "") -> bool:
		return active

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append({"t": type, "p": payload, "to": target_peer})
		if type == under_way:
			return true
		if on_command_sent.is_valid():
			on_command_sent.call(my_peer, type, payload, target_peer)
		for pid in peers_by_id:
			if int(pid) == my_peer:
				continue
			if target_peer != 0 and int(pid) != target_peer:
				continue
			var dst_main: Node = main_by_peer.get(int(pid))
			if dst_main != null and is_instance_valid(dst_main):
				AmbushFacade.deliver_command(dst_main, type, payload, my_peer)
		return true

	func broadcast_unit_visible(gu: GameUnit, _vis: bool) -> void:
		var reserve := bool(gu.unit_properties.get("ambush_reserve", false))
		var arrived_rnd := int(gu.unit_properties.get("ambush_arrived_round", 0))
		for pid in peers_by_id:
			if int(pid) == my_peer:
				continue
			var other: WiredAmbushNet = peers_by_id[pid]
			if other.army_manager != null:
				var ogu: GameUnit = other.army_manager.get_game_unit_by_id(gu.unit_id)
				if ogu != null:
					ogu.unit_properties["ambush_reserve"] = reserve
					if arrived_rnd > 0:
						ogu.unit_properties["ambush_arrived_round"] = arrived_rnd
					for i in mini(gu.models.size(), ogu.models.size()):
						var sm: ModelInstance = gu.models[i]
						var dm: ModelInstance = ogu.models[i]
						if sm.node != null and dm.node != null:
							dm.node.global_position = sm.node.global_position

	func broadcast_unit_property(gu: GameUnit, key: String, value: Variant) -> void:
		if gu == null:
			return
		for pid in peers_by_id:
			if int(pid) == my_peer:
				continue
			var other: WiredAmbushNet = peers_by_id[pid]
			if other.army_manager != null:
				var ogu: GameUnit = other.army_manager.get_game_unit_by_id(gu.unit_id)
				if ogu != null:
					ogu.unit_properties[key] = value

	func broadcast_move_batch(batch: Array) -> void:
		for pid in peers_by_id:
			if int(pid) == my_peer:
				continue
			for gu: GameUnit in (peers_by_id[pid] as WiredAmbushNet).army_manager.game_units.values():
				for m: ModelInstance in gu.models:
					for i in range(0, batch.size() - 3, 4):
						if m.node != null and m.node.get_meta("network_id", -1) == int(batch[i]):
							m.node.global_position = Vector3(batch[i + 1], batch[i + 2], batch[i + 3])

	func broadcast_log_event(_category: int, _text: String, _ai: bool = false, _detail: String = "") -> void:
		pass

	func _remote_call(_method: String, _args: Array, _target_peer: int = 0) -> void:
		pass


var _tables: Array = []
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_tables.clear()


func after_test() -> void:
	for t in _tables:
		if is_instance_valid(t["main"]):
			CoreActivation.reset_all(t["main"])
			t["main"].network_manager = t["real_net"]
			t["main"].radial_menu_controller.network_manager = t["real_net"]
			t["main"].object_manager._network_manager = t["real_net"]
	for t in _tables:
		if is_instance_valid(t["net"]):
			t["net"].free()
	_tables.clear()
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
	var hnet: WiredAmbushNet = auto_free(WiredAmbushNet.new())
	var gnet: WiredAmbushNet = auto_free(WiredAmbushNet.new())
	hnet.is_host = true
	hnet.my_slot = 1
	hnet.my_peer = 1
	hnet.connected_peers = [42]
	hnet.validated_peers = {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42}
	hnet.army_manager = hmain.opr_army_manager
	gnet.is_host = false
	gnet.my_slot = 2
	gnet.my_peer = 42
	gnet.peer_to_slot = {1: 1, 42: 2}
	gnet.slot_to_peer = {1: 1, 2: 42}
	gnet.army_manager = gmain.opr_army_manager
	hnet.peers_by_id = {1: hnet, 42: gnet}
	gnet.peers_by_id = {1: hnet, 42: gnet}
	hnet.main_by_peer = {1: hmain, 42: gmain}
	gnet.main_by_peer = {1: hmain, 42: gmain}
	hmain.network_manager = hnet
	hmain.radial_menu_controller.network_manager = hnet
	hmain.object_manager._network_manager = hnet
	gmain.network_manager = gnet
	gmain.radial_menu_controller.network_manager = gnet
	gmain.object_manager._network_manager = gnet
	hmain.solo_ai_slots = {3: true}
	hmain.solo_coop_table = true
	gmain.solo_ai_slots = {3: true}
	gmain.solo_coop_table = true
	hmain.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	gmain.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	hmain.opr_army_manager.current_round = 2
	gmain.opr_army_manager.current_round = 2
	AmbushFacade.set_ambush_timeout(hmain, 3.0)
	_tables.append({"runner": hrun, "main": hmain, "net": hnet, "real_net": hreal})
	_tables.append({"runner": grun, "main": gmain, "net": gnet, "real_net": greal})
	return {"hmain": hmain, "gmain": gmain, "hnet": hnet, "gnet": gnet}


func _make_both(hmain: Node, gmain: Node, pid: int, uname: String, x_in: float, z_in: float = 0.0,
		rules: Array = [], reserve: bool = false) -> Dictionary:
	var hu := ParityTable._make_unit(hmain, {
		"player": pid, "name": uname, "models": 1, "x_in": x_in, "z_step_in": 1.2,
		"tough": 1, "quality": 4, "defense": 4, "game_system": "gf",
		"faction_folder": "battle_brothers", "rules": rules,
	}, {})
	(hu.models[0] as ModelInstance).node.global_position = Vector3(x_in * INCH, 0.0, z_in * INCH)
	var gu := ParityTable._make_unit(gmain, {
		"player": pid, "name": uname, "models": 1, "x_in": x_in, "z_step_in": 1.2,
		"tough": 1, "quality": 4, "defense": 4, "game_system": "gf",
		"faction_folder": "battle_brothers", "rules": rules,
	}, {})
	gmain.opr_army_manager.game_units.erase(gu.unit_id)
	gu.unit_id = hu.unit_id
	gmain.opr_army_manager.game_units[gu.unit_id] = gu
	(gu.models[0] as ModelInstance).node.global_position = Vector3(x_in * INCH, 0.0, z_in * INCH)
	if reserve:
		hu.unit_properties["ambush_reserve"] = true
		gu.unit_properties["ambush_reserve"] = true
	return {"h": hu, "g": gu}


func _sync_unit_pos_to_host(gu: GameUnit, hu: GameUnit) -> void:
	(hu.models[0] as ModelInstance).node.global_position = (gu.models[0] as ModelInstance).node.global_position


func _drive_panel_once(main: Node, unit_to_place: GameUnit, land_pos: Vector3, mirror_unit: GameUnit = null,
		record_log: Array = [], tag: String = "") -> void:
	for _i in 120:
		await get_tree().process_frame
		if not is_instance_valid(main):
			return
		if AmbushFacade.deploy_panel_visible(main):
			if not tag.is_empty():
				record_log.append(tag)
			if unit_to_place != null:
				(unit_to_place.models[0] as ModelInstance).node.global_position = land_pos
				if mirror_unit != null:
					_sync_unit_pos_to_host(unit_to_place, mirror_unit)
				var btn := AmbushFacade.deploy_panel_button(main, "Unit placed")
				if btn != null:
					btn.pressed.emit()
					return
			else:
				var wbtn := AmbushFacade.deploy_panel_button(main, "None this round")
				if wbtn != null:
					wbtn.pressed.emit()
					return


func test_partner_ambush_reserve_asked_at_partners_table_and_alternates_with_ai() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredAmbushNet = pair["hnet"]

	# Live P1 at (-10, 0), live P3 AI at (+18, 0). Only P2 and AI P3 have Ambush reserves!
	_make_both(hmain, gmain, 1, "Host Live", -10.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 18.0, 0.0)
	var p2_drop := _make_both(hmain, gmain, 2, "Partner Drop", -48.0, 0.0, ["Ambush"], true)
	var ai_drop := _make_both(hmain, gmain, 3, "AI Drop", 48.0, 0.0, ["Ambush"], true)

	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	hmain.solo_controller.ambush_reserve = [ai_drop["h"]]
	SoloHarness.start(gmain, [3], 1)
	SoloHarness.instant(gmain)
	SoloHarness.fast(gmain)
	AmbushFacade.set_ai_took_last(hmain, true)

	# Drive guest's table: land Partner Drop right beside Host Live (-6, 0) — legal because P1 is
	# partner (NOT enemy), and >20" from AI Live (+18, 0)!
	var ask_log: Array = []
	_drive_panel_once(gmain, p2_drop["g"], Vector3(-6.0 * INCH, 0.0, 0.0), p2_drop["h"], ask_log, "P2")

	await AmbushFacade.run_arrivals(hmain, 2)
	await E2EBoot.settle(get_tree(), 4)

	var reqs := hnet.sent.filter(func(e: Dictionary) -> bool: return str(e["t"]) == "request_ambush_turn")
	assert_int(reqs.size()).override_failure_message(
		"host must ask P2's table via request_ambush_turn for P2's reserve").is_greater_equal(1)
	if not reqs.is_empty():
		assert_int(int(reqs[0]["to"])).is_equal(42)
		assert_int(int((reqs[0]["p"] as Dictionary).get("slot", 0))).is_equal(2)
	assert_bool(SoloController.unit_in_reserve(p2_drop["g"])).override_failure_message(
		"Partner Drop must land and clear ambush_reserve at guest").is_false()
	assert_bool(SoloController.unit_in_reserve(p2_drop["h"])).override_failure_message(
		"Partner Drop reserve release must reach host").is_false()
	assert_bool(SoloController.unit_in_reserve(ai_drop["h"])).override_failure_message(
		"NACHTMAHR reserve must also arrive in alternation").is_false()
	# NACHTMAHR's landed unit must stay >9" clear of P2's newly landed Partner Drop!
	var ai_pos: Vector3 = ((ai_drop["h"] as GameUnit).models[0] as ModelInstance).node.global_position
	var p2_pos: Vector3 = ((p2_drop["h"] as GameUnit).models[0] as ModelInstance).node.global_position
	var dist_in := Vector2(ai_pos.x - p2_pos.x, ai_pos.z - p2_pos.z).length() / INCH
	assert_float(dist_in).override_failure_message(
		"NACHTMAHR arrival must respect P2's newly landed unit (>9\" away)").is_greater(8.5)


func test_both_partners_hold_reserves_one_per_team_turn_and_last_placer_asked_second() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]

	_make_both(hmain, gmain, 1, "Host Live", -20.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 20.0, 0.0)
	var p1_a := _make_both(hmain, gmain, 1, "Host Drop A", -48.0, -4.0, ["Ambush"], true)
	var p1_b := _make_both(hmain, gmain, 1, "Host Drop B", -48.0, 4.0, ["Ambush"], true)
	var p2_d := _make_both(hmain, gmain, 2, "Partner Drop", -48.0, 0.0, ["Ambush"], true)
	var ai_d := _make_both(hmain, gmain, 3, "AI Drop", 48.0, 0.0, ["Ambush"], true)

	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	hmain.solo_controller.ambush_reserve = [ai_d["h"]]
	SoloHarness.start(gmain, [3], 1)
	SoloHarness.instant(gmain)
	SoloHarness.fast(gmain)
	AmbushFacade.set_ai_took_last(hmain, true)

	# Watcher coroutine: drives whichever table opens its Ambush panel, recording order!
	var order: Array = []
	var h_placed := [false, false]
	var g_placed := [false]
	var running := [true]
	var watcher := func() -> void:
		while running[0]:
			await get_tree().process_frame
			if not is_instance_valid(hmain) or not is_instance_valid(gmain):
				return
			if not h_placed[0] and AmbushFacade.deploy_panel_visible(hmain):
				order.append("P1")
				h_placed[0] = true
				((p1_a["h"] as GameUnit).models[0] as ModelInstance).node.global_position = Vector3(-16.0 * INCH, 0.0, -6.0 * INCH)
				var b1 := AmbushFacade.deploy_panel_button(hmain, "Unit placed")
				if b1 != null:
					b1.pressed.emit()
				await get_tree().process_frame
				await get_tree().process_frame
			elif not g_placed[0] and AmbushFacade.deploy_panel_visible(gmain):
				order.append("P2")
				g_placed[0] = true
				((p2_d["g"] as GameUnit).models[0] as ModelInstance).node.global_position = Vector3(-16.0 * INCH, 0.0, 6.0 * INCH)
				_sync_unit_pos_to_host(p2_d["g"], p2_d["h"])
				var b2 := AmbushFacade.deploy_panel_button(gmain, "Unit placed")
				if b2 != null:
					b2.pressed.emit()
				await get_tree().process_frame
				await get_tree().process_frame
			elif h_placed[0] and not h_placed[1] and AmbushFacade.deploy_panel_visible(hmain):
				order.append("P1")
				h_placed[1] = true
				((p1_b["h"] as GameUnit).models[0] as ModelInstance).node.global_position = Vector3(-12.0 * INCH, 0.0, 0.0)
				var b3 := AmbushFacade.deploy_panel_button(hmain, "Unit placed")
				if b3 != null:
					b3.pressed.emit()
				await get_tree().process_frame
				await get_tree().process_frame
	watcher.call()

	await AmbushFacade.run_arrivals(hmain, 2)
	running[0] = false
	await E2EBoot.settle(get_tree(), 4)

	# Team turn 1: P1 placed Host Drop A (ends team turn -> AI lands AI Drop).
	# Team turn 2: P1 placed last, so P2 MUST be asked FIRST (places Partner Drop).
	# Team turn 3: P1 places Host Drop B.
	assert_array(order).override_failure_message(
		"partner who placed last must be asked second next time (P1 -> P2 -> P1)").is_equal(["P1", "P2", "P1"])
	assert_bool(SoloController.unit_in_reserve(p1_a["h"])).is_false()
	assert_bool(SoloController.unit_in_reserve(p2_d["h"])).is_false()
	assert_bool(SoloController.unit_in_reserve(p1_b["h"])).is_false()
	assert_bool(SoloController.unit_in_reserve(ai_d["h"])).is_false()


func test_away_partner_keeps_reserves_for_next_round_without_stalling() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredAmbushNet = pair["hnet"]

	_make_both(hmain, gmain, 1, "Host Live", -18.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 18.0, 0.0)
	var away_drop := _make_both(hmain, gmain, 2, "Away Drop", -48.0, 0.0, ["Ambush"], true)
	var ai_drop := _make_both(hmain, gmain, 3, "AI Drop", 48.0, 0.0, ["Ambush"], true)

	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	hmain.solo_controller.ambush_reserve = [ai_drop["h"]]
	SoloHarness.start(gmain, [3], 1)
	SoloHarness.instant(gmain)
	SoloHarness.fast(gmain)
	AmbushFacade.set_ai_took_last(hmain, true)

	# Round 2: P2 is AWAY (disconnected): host must not stall, Away Drop stays in reserve, AI arrives.
	hnet.connected_peers = []
	hnet.peer_to_slot = {1: 1}
	hnet.slot_to_peer = {1: 1}
	await AmbushFacade.run_arrivals(hmain, 2)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(SoloController.unit_in_reserve(away_drop["h"])).override_failure_message(
		"away partner's reserve must stay in reserve in round 2").is_true()
	assert_bool(SoloController.unit_in_reserve(ai_drop["h"])).override_failure_message(
		"NACHTMAHR must still land while partner is away").is_false()

	# Round 3: P2 returns! Host now asks P2 for Away Drop and P2 places it.
	hnet.connected_peers = [42]
	hnet.peer_to_slot = {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42}
	hmain.opr_army_manager.current_round = 3
	gmain.opr_army_manager.current_round = 3
	_drive_panel_once(gmain, away_drop["g"], Vector3(-12.0 * INCH, 0.0, 0.0), away_drop["h"])
	await AmbushFacade.run_arrivals(hmain, 3)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(SoloController.unit_in_reserve(away_drop["h"])).override_failure_message(
		"returned partner must be asked again in round 3 and land Away Drop").is_false()


func test_a_partner_who_returns_within_the_round_gets_no_offer_before_the_next() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredAmbushNet = pair["hnet"]
	_make_both(hmain, gmain, 1, "Host Live", -18.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 18.0, 0.0)
	var away := _make_both(hmain, gmain, 2, "Away Drop", -48.0, 0.0, ["Ambush"], true)
	var ai_drop := _make_both(hmain, gmain, 3, "AI Drop", 48.0, 0.0, ["Ambush"], true)
	for main: Node in [hmain, gmain]:
		SoloHarness.start(main, [3], 1)
		SoloHarness.instant(main)
		SoloHarness.fast(main)
	hmain.solo_controller.ambush_reserve = [ai_drop["h"]]
	AmbushFacade.set_ai_took_last(hmain, true)
	AmbushFacade.set_ambush_timeout(hmain, 0.25)
	hnet.connected_peers = []
	hnet.peer_to_slot = {1: 1}
	hnet.slot_to_peer = {1: 1}
	var back := [false]
	hnet.on_command_sent = func(_peer: int, type: String, payload: Variant, _to: int) -> void:
		if not back[0] and type == "ambush_placing" and int((payload as Dictionary)["slot"]) == 3:   # NACHTMAHR's turn
			back[0] = true
			hnet.connected_peers = [42]
			hnet.peer_to_slot = {1: 1, 42: 2}
			hnet.slot_to_peer = {1: 1, 2: 42}

	await AmbushFacade.run_arrivals(hmain, 2)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(back[0]).override_failure_message("fixture: the partner did not return during the arrivals").is_true()
	assert_int(hnet.sent.filter(func(e: Dictionary) -> bool: return e.get("t") == "request_ambush_turn").size()) \
		.override_failure_message("the partner who was away is asked in the same round").is_equal(0)
	assert_bool(SoloController.unit_in_reserve(away["h"])).is_true()
	assert_bool(SoloController.unit_in_reserve(ai_drop["h"])).is_false()


## One player-side turn with a unit of each partner in reserve, and the computer's drop: NACHTMAHR took the last activation, so
## the humans open. Player 2 has left the room; `back` returns their seat to it.
func _boot_away_partner() -> Dictionary:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredAmbushNet = pair["hnet"]
	_make_both(hmain, gmain, 1, "Host Live", -18.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 18.0, 0.0)
	pair["p1"] = _make_both(hmain, gmain, 1, "Host Drop", -48.0, -4.0, ["Ambush"], true)
	pair["p2"] = _make_both(hmain, gmain, 2, "Partner Drop", -48.0, 4.0, ["Ambush"], true)
	var ai_drop := _make_both(hmain, gmain, 3, "AI Drop", 48.0, 0.0, ["Ambush"], true)
	for main: Node in [hmain, gmain]:
		SoloHarness.start(main, [3], 1)
		SoloHarness.instant(main)
		SoloHarness.fast(main)
	hmain.solo_controller.ambush_reserve = [ai_drop["h"]]
	AmbushFacade.set_ai_took_last(hmain, true)
	hnet.connected_peers = []
	hnet.peer_to_slot = {1: 1}
	hnet.slot_to_peer = {1: 1}
	pair["back"] = func() -> void:
		hnet.connected_peers = [42]
		hnet.peer_to_slot = {1: 1, 42: 2}
		hnet.slot_to_peer = {1: 1, 2: 42}
	return pair


func _asks(net: WiredAmbushNet) -> int:
	return net.sent.filter(func(e: Dictionary) -> bool: return e.get("t") == "request_ambush_turn").size()


func test_a_partner_who_is_back_when_their_offer_comes_is_asked_and_arrives() -> void:
	var pair := await _boot_away_partner()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	(func() -> void:
		for _i in 600:
			await get_tree().process_frame
			if is_instance_valid(hmain) and AmbushFacade.deploy_panel_button(hmain, "Unit placed") != null:
				(pair["back"] as Callable).call()   # back before player 1 confirms
				await _drive_panel_once(hmain, pair["p1"]["h"], Vector3(-12.0 * INCH, 0.0, -4.0 * INCH))
				break
		for _i in 600:
			await get_tree().process_frame
			if is_instance_valid(gmain) and AmbushFacade.deploy_panel_button(gmain, "Unit placed") != null:
				await _drive_panel_once(gmain, pair["p2"]["g"], Vector3(-12.0 * INCH, 0.0, 4.0 * INCH), pair["p2"]["h"])
				break
	).call()
	await AmbushFacade.run_arrivals(hmain, 2)
	await E2EBoot.settle(get_tree(), 4)
	assert_int(_asks(pair["hnet"])).override_failure_message("the partner who is back is not asked").is_equal(1)
	assert_bool(SoloController.unit_in_reserve(pair["p1"]["h"])).is_false()
	assert_bool(SoloController.unit_in_reserve(pair["p2"]["h"])).override_failure_message("the partner's unit did not arrive").is_false()


func test_a_partner_who_was_away_at_their_offer_is_not_asked_after_the_computers_drop() -> void:
	var pair := await _boot_away_partner()
	var hmain: Node = pair["hmain"]
	var hnet: WiredAmbushNet = pair["hnet"]
	var back := [false]
	hnet.on_command_sent = func(_peer: int, type: String, payload: Variant, _to: int) -> void:
		if not back[0] and type == "ambush_placing" and int((payload as Dictionary).get("slot", 0)) == 3:   # NACHTMAHR's turn
			back[0] = true
			(pair["back"] as Callable).call()
	_drive_panel_once(hmain, pair["p1"]["h"], Vector3(-12.0 * INCH, 0.0, -4.0 * INCH))
	await AmbushFacade.run_arrivals(hmain, 2, {"last_human_placer": 1})   # player 1 placed last: player 2's offer comes first
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(back[0]).override_failure_message("fixture: the partner did not return during the arrivals").is_true()
	assert_bool(SoloController.unit_in_reserve(pair["p1"]["h"])).is_false()
	assert_int(_asks(hnet)).override_failure_message("a partner who missed their offer is asked again").is_equal(0)
	assert_bool(SoloController.unit_in_reserve(pair["p2"]["h"])).is_true()


func test_an_answer_during_the_computers_drop_after_the_limit_counts_for_nothing_in_the_last_round() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredAmbushNet = pair["hnet"]
	var gnet: WiredAmbushNet = pair["gnet"]
	_make_both(hmain, gmain, 1, "Host Live", -20.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 20.0, 0.0)
	var drop := _make_both(hmain, gmain, 2, "Partner Drop", -48.0, 0.0, ["Ambush"], true)
	var ai_drop := _make_both(hmain, gmain, 3, "AI Drop", 48.0, 0.0, ["Ambush"], true)
	for main: Node in [hmain, gmain]:
		main.opr_army_manager.current_round = 4
		SoloHarness.start(main, [3], 1)
		SoloHarness.instant(main)
		SoloHarness.fast(main)
	hmain.solo_controller.ambush_reserve = [ai_drop["h"]]
	AmbushFacade.set_ai_took_last(hmain, true)
	AmbushFacade.set_ambush_timeout(hmain, 0.6)
	gnet.under_way = "ambush_turn_done"   # the partner confirms, the answer stays on the wire
	var late := [false, ""]
	hnet.on_command_sent = func(_peer: int, type: String, payload: Variant, _to: int) -> void:
		if not late[0] and type == "ambush_placing" and int((payload as Dictionary).get("slot", 0)) == 3:
			var answers := gnet.sent.filter(func(e: Dictionary) -> bool: return e["t"] == "ambush_turn_done")
			if not answers.is_empty():
				late[0] = true
				AmbushFacade.deliver_command(hmain, "ambush_turn_done", answers[0]["p"], 42)
				late[1] = AmbushFacade.log_text(hmain)
	_drive_panel_once(gmain, drop["g"], Vector3(-12.0 * INCH, 0.0, 0.0), drop["h"])
	await AmbushFacade.run_arrivals(hmain, 4)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(late[0]).override_failure_message("fixture: the answer did not arrive during the computer's drop").is_true()
	assert_str(late[1]).contains("the answer came after the time limit")
	assert_str(late[1]).override_failure_message("called lost before the arrivals were over").not_contains("is lost")
	assert_bool(SoloController.unit_in_reserve(drop["h"])).is_true()
	var log_text: String = AmbushFacade.log_text(hmain)
	assert_int(log_text.count("Partner Drop does not arrive: P2's answer did not come in time. It is lost, this is the last round.")) \
		.override_failure_message(log_text).is_equal(1)


func test_partner_who_passes_is_not_asked_again_same_round() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]

	_make_both(hmain, gmain, 1, "Host Live", -20.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 20.0, 0.0)
	var p1_a := _make_both(hmain, gmain, 1, "Host Drop A", -48.0, -4.0, ["Ambush"], true)
	var p2_c := _make_both(hmain, gmain, 2, "Partner Drop C", -48.0, 0.0, ["Ambush"], true)
	var ai_d := _make_both(hmain, gmain, 3, "AI Drop", 48.0, 0.0, ["Ambush"], true)

	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	hmain.solo_controller.ambush_reserve = [ai_d["h"]]
	SoloHarness.start(gmain, [3], 1)
	SoloHarness.instant(gmain)
	SoloHarness.fast(gmain)
	AmbushFacade.set_ai_took_last(hmain, true)

	var p1_asks := [0]
	var g_placed := [false]
	var running := [true]
	var watcher := func() -> void:
		while running[0]:
			await get_tree().process_frame
			if not is_instance_valid(hmain) or not is_instance_valid(gmain):
				return
			if AmbushFacade.deploy_panel_visible(hmain):
				p1_asks[0] += 1
				var wbtn := AmbushFacade.deploy_panel_button(hmain, "None this round")
				if wbtn != null:
					wbtn.pressed.emit()
				await get_tree().process_frame
				await get_tree().process_frame
			elif not g_placed[0] and AmbushFacade.deploy_panel_visible(gmain):
				g_placed[0] = true
				((p2_c["g"] as GameUnit).models[0] as ModelInstance).node.global_position = Vector3(-14.0 * INCH, 0.0, 0.0)
				_sync_unit_pos_to_host(p2_c["g"], p2_c["h"])
				var b2 := AmbushFacade.deploy_panel_button(gmain, "Unit placed")
				if b2 != null:
					b2.pressed.emit()
				await get_tree().process_frame
				await get_tree().process_frame
	watcher.call()

	await AmbushFacade.run_arrivals(hmain, 2)
	running[0] = false
	await E2EBoot.settle(get_tree(), 4)
	assert_int(p1_asks[0]).override_failure_message(
		"partner who explicitly passed ('None this round') must NOT be asked again in the same round").is_equal(1)
	assert_bool(SoloController.unit_in_reserve(p1_a["h"])).is_true()
	assert_bool(SoloController.unit_in_reserve(p2_c["h"])).is_false()


func test_save_and_load_during_arrivals_preserves_partner_order() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]

	_make_both(hmain, gmain, 1, "Host Live", -20.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 20.0, 0.0)
	var p1_a := _make_both(hmain, gmain, 1, "Host Drop A", -48.0, -4.0, ["Ambush"], true)
	var p1_b := _make_both(hmain, gmain, 1, "Host Drop B", -48.0, 4.0, ["Ambush"], true)
	var p2_c := _make_both(hmain, gmain, 2, "Partner Drop C", -48.0, 0.0, ["Ambush"], true)
	var ai_d := _make_both(hmain, gmain, 3, "AI Drop", 48.0, 0.0, ["Ambush"], true)

	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	hmain.solo_controller.ambush_reserve = [ai_d["h"]]
	SoloHarness.start(gmain, [3], 1)
	SoloHarness.instant(gmain)
	SoloHarness.fast(gmain)
	AmbushFacade.set_ai_took_last(hmain, true)

	# Run until P1 places Host Drop A and P2's panel opens; save a real .nml file in that pause!
	var saved_open := {}
	var p1_done := [false]
	var saved_now := [false]
	var running := [true]
	var pause_watcher := func() -> void:
		while running[0]:
			await get_tree().process_frame
			if not is_instance_valid(hmain) or not is_instance_valid(gmain):
				return
			if not p1_done[0] and AmbushFacade.deploy_panel_visible(hmain):
				p1_done[0] = true
				((p1_a["h"] as GameUnit).models[0] as ModelInstance).node.global_position = Vector3(-16.0 * INCH, 0.0, -6.0 * INCH)
				var b1 := AmbushFacade.deploy_panel_button(hmain, "Unit placed")
				if b1 != null:
					b1.pressed.emit()
				await get_tree().process_frame
				await get_tree().process_frame
			elif p1_done[0] and not saved_now[0] and AmbushFacade.deploy_panel_visible(gmain):
				saved_now[0] = true
				hmain.save_manager.save_game("user://coop_2c_pause.nml")
				var wbtn := AmbushFacade.deploy_panel_button(gmain, "None this round")
				if wbtn != null:
					wbtn.pressed.emit()
				await get_tree().process_frame
				await get_tree().process_frame
			elif saved_now[0] and AmbushFacade.deploy_panel_visible(hmain):
				var w2 := AmbushFacade.deploy_panel_button(hmain, "None this round")
				if w2 != null:
					w2.pressed.emit()
				await get_tree().process_frame
	pause_watcher.call()

	await AmbushFacade.run_arrivals(hmain, 2)
	running[0] = false
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(saved_now[0]).is_true()

	# Read the real saved .nml file back and confirm open_arrivals persisted last_human_placer == 1!
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://coop_2c_pause.nml"))
	assert_bool(parsed is Dictionary).is_true()
	var gs: Dictionary = (parsed as Dictionary).get("game_state", {}) if parsed is Dictionary else {}
	var rs: Dictionary = gs.get("rule_state", {})
	saved_open = rs.get("open_arrivals", {})
	assert_int(int(saved_open.get("last_human_placer", 0))).override_failure_message(
		"saving in the pause after P1's placement must persist last_human_placer == 1").is_equal(1)
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://coop_2c_pause.nml"))
	assert_object(p1_b).is_not_null()
	assert_object(p2_c).is_not_null()


func test_timeout_on_partner_closes_stale_prompt_on_handover() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]

	_make_both(hmain, gmain, 1, "Host Live", -20.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 20.0, 0.0)
	var p1_b := _make_both(hmain, gmain, 1, "Host Drop B", -48.0, 4.0, ["Ambush"], true)
	var p2_c := _make_both(hmain, gmain, 2, "Partner Drop C", -48.0, 0.0, ["Ambush"], true)

	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	SoloHarness.start(gmain, [3], 1)
	SoloHarness.instant(gmain)
	SoloHarness.fast(gmain)
	AmbushFacade.set_ai_took_last(hmain, true)
	AmbushFacade.set_ambush_timeout(hmain, 0.25)

	# Seed open_arrivals with last_human_placer == 1 so P2 is asked first; P2 ignores its panel
	# until timeout, then host switches to P1 -> P2's panel MUST close!
	var guest_closed_when_host_opened := [false]
	var running := [true]
	var watcher := func() -> void:
		while running[0]:
			await get_tree().process_frame
			if not is_instance_valid(hmain) or not is_instance_valid(gmain):
				return
			if AmbushFacade.deploy_panel_visible(hmain):
				guest_closed_when_host_opened[0] = not AmbushFacade.deploy_panel_visible(gmain)
				((p1_b["h"] as GameUnit).models[0] as ModelInstance).node.global_position = Vector3(-14.0 * INCH, 0.0, 0.0)
				var b1 := AmbushFacade.deploy_panel_button(hmain, "Unit placed")
				if b1 != null:
					b1.pressed.emit()
				running[0] = false
	watcher.call()

	await AmbushFacade.run_arrivals(hmain, 2, {"last": 2, "passed": {}, "last_human_placer": 1})
	running[0] = false
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(guest_closed_when_host_opened[0]).override_failure_message(
		"handover after P2 timeout must broadcast ambush_placing and close P2's stale prompt").is_true()
	assert_bool(SoloController.unit_in_reserve(p2_c["h"])).is_true()


## 2c: one unit arrives per turn. Whatever else of P2 stands on the table when the turn moves on waits on its tray again,
## on BOTH tables: its drop came too late (with and without its confirmation on the way), the link was lost after the
## drop, P2 still holds it when the time runs out, the drop is still on its way then (also with the link gone right after,
## when no further word of P2 arrives), or it already stood there when the question opened (a save loaded in between) and
## P2 keeps it waiting. P1's unit, standing there meanwhile, is not touched.
func test_of_two_drops_only_one_arrives_and_the_other_waits_on_the_tray_again(how: String,
		test_parameters := [["late"], ["late, confirmed"], ["link lost"], ["still held"], ["in flight"], ["in flight, link lost"], ["stood there before"]]) -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredAmbushNet = pair["hnet"]
	_make_both(hmain, gmain, 1, "Host Live", -20.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 20.0, 0.0)
	var p1_b := _make_both(hmain, gmain, 1, "Host Drop B", -48.0, 4.0, ["Ambush"], true)
	var p2_c := _make_both(hmain, gmain, 2, "Partner Drop C", -48.0, 0.0, ["Ambush"], true)
	var hers: Node3D = (p2_c["h"] as GameUnit).models[0].node
	var his: Node3D = (p2_c["g"] as GameUnit).models[0].node
	hers.set_meta("network_id", 9001)
	his.set_meta("network_id", 9001)
	hers.reparent(hmain.object_manager)   # where the host's receiver looks for a moved piece
	var on_table := Vector3(-14.0 * INCH, 0.0, 6.0 * INCH)
	if how == "stood there before":
		hers.global_position = on_table
		his.global_position = on_table
	for main: Node in [hmain, gmain]:
		SoloHarness.start(main, [3], 1)
		SoloHarness.instant(main)
		SoloHarness.fast(main)
	AmbushFacade.set_ai_took_last(hmain, true)
	AmbushFacade.set_ambush_timeout(hmain, 1.0)
	if how == "late, confirmed":
		pair["gnet"].under_way = "ambush_turn_done"

	var half: float = hmain.table.table_size.x * 0.3048 * 0.5
	var flight := {"dropped": false, "landed": false, "gone_at_p1": false}
	var in_flight := how.begins_with("in flight")
	var unlink := func() -> void:
		hnet.slot_to_peer.erase(2)
		hnet.peer_to_slot.erase(42)
		hnet.connected_peers = []
	hnet.on_command_sent = func(_peer: int, type: String, payload: Variant, _to: int) -> void:
		if flight["dropped"] and not flight["landed"] and type == "ambush_placing" and int((payload as Dictionary)["slot"]) != 2:
			flight["landed"] = true
			if how == "in flight, link lost":
				hnet.peers_by_id.erase(42)   # nothing reaches P2 any more, so no word of P2 follows the move
			# Dropped in time at P2's table, landing after the host has moved on: through the host's own receiver.
			hnet._on_raw_command(42, MPCommand.encode("rpc", 1, {"m": "move_objects_batch_networked",
				"a": [[9001, on_table.x, on_table.y, on_table.z]]}, hnet.table_number.wire()))
			if how == "in flight, link lost":
				unlink.call()

	var running := [true]
	var watcher := func() -> void:
		var acted := false
		while running[0]:
			await get_tree().process_frame
			if not is_instance_valid(hmain) or not is_instance_valid(gmain):
				return
			if not acted and AmbushFacade.deploy_panel_visible(gmain):
				acted = true
				(p1_b["h"] as GameUnit).models[0].node.global_position = Vector3(-14.0 * INCH, 0.0, 0.0)   # P1's, early
				if how == "stood there before":
					AmbushFacade.deploy_panel_button(gmain, "None this round").pressed.emit()
					continue
				if how == "still held":
					AmbushFacade.hold_drag(gmain, his, on_table)
					assert_bool(AmbushFacade.is_dragging(gmain) and absf(his.global_position.x) < 0.9).override_failure_message(
						"fixture: P2 does not hold the unit over the table: dragging=%s at %s" % [AmbushFacade.is_dragging(gmain), his.global_position]).is_true()
				else:
					his.global_position = on_table
				if not in_flight:
					hers.global_position = on_table   # the drag reaches the host
				flight["dropped"] = in_flight
				if how == "late, confirmed":
					AmbushFacade.deploy_panel_button(gmain, "Unit placed").pressed.emit()
				if how == "link lost":
					unlink.call()
			if AmbushFacade.deploy_panel_visible(hmain):
				flight["gone_at_p1"] = absf(hers.global_position.x) > half   # P2 may be asked again later in the round
				AmbushFacade.deploy_panel_button(hmain, "Unit placed").pressed.emit()
				running[0] = false
	watcher.call()

	await AmbushFacade.run_arrivals(hmain, 2, {"last": 2, "passed": {}, "last_human_placer": 1})
	running[0] = false
	await E2EBoot.settle(get_tree(), 6)
	assert_bool(flight["landed"]).override_failure_message("fixture: the late landing").is_equal(in_flight)
	if how == "still held":
		assert_bool(AmbushFacade.is_dragging(gmain)).override_failure_message("P2 still holds the unit").is_false()
		AmbushFacade.release_drag(gmain)
		await E2EBoot.settle(get_tree(), 6)
	assert_bool(SoloController.unit_in_reserve(p1_b["h"])).override_failure_message("fixture: P1's unit did not arrive").is_false()
	assert_bool(SoloController.unit_in_reserve(p2_c["h"])).is_true()
	assert_bool(flight["gone_at_p1"]).override_failure_message("P2's unit still stands when P1's turn starts").is_true()
	assert_float(absf(hers.global_position.x)).override_failure_message(
		"host's table: P2's unit still stands on the table").is_greater(half)
	if not how.ends_with("link lost"):
		assert_vector(his.global_position).override_failure_message(
			"the two tables do not show the same place").is_equal_approx(hers.global_position, Vector3.ONE * 0.002)
	assert_str(str(hmain.battle_log.entries())).contains("Partner Drop C did not arrive").not_contains("after the time limit")


func test_one_confirmation_admits_one_unit() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredAmbushNet = pair["hnet"]
	hnet.active = false
	hmain.solo_coop_table = false
	hmain.solo_ai_slots = {3: true}
	_make_both(hmain, gmain, 1, "Host Live", -18.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 18.0, 0.0)
	var first: GameUnit = _make_both(hmain, gmain, 1, "Drop One", -48.0, 0.0, ["Ambush"], true)["h"]
	var second: GameUnit = _make_both(hmain, gmain, 1, "Drop Two", -48.0, 4.0, ["Ambush"], true)["h"]
	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	AmbushFacade.set_ai_took_last(hmain, false)

	var seen := {"both_kept": false}
	var running := [true]
	var watcher := func() -> void:
		var presses := 0
		while running[0]:
			await get_tree().process_frame
			if not is_instance_valid(hmain) or not AmbushFacade.deploy_panel_visible(hmain):
				continue
			presses += 1
			if presses == 1:
				first.models[0].node.global_position = Vector3(-12.0 * INCH, 0.0, 0.0)
				second.models[0].node.global_position = Vector3(-12.0 * INCH, 0.0, 6.0 * INCH)
			elif presses == 2:
				seen["both_kept"] = SoloController.unit_in_reserve(first) and SoloController.unit_in_reserve(second)
				second.models[0].node.global_position = Vector3(-48.0 * INCH, 0.0, 4.0 * INCH)
			elif presses > 2:
				AmbushFacade.deploy_panel_button(hmain, "None this round").pressed.emit()
				continue
			AmbushFacade.deploy_panel_button(hmain, "Unit placed").pressed.emit()
			await get_tree().process_frame
	watcher.call()

	await AmbushFacade.run_arrivals(hmain, 2)
	running[0] = false
	assert_bool(seen["both_kept"]).override_failure_message("one confirmation admitted two units").is_true()
	assert_bool(SoloController.unit_in_reserve(first)).is_false()
	assert_str(str(hmain.battle_log.entries())).contains("only one unit arrives per turn")

## The host judges a guest's answer: one that names two units takes neither, and the question goes out again. It keeps the
## deadline of its first sending: a refused answer buys no time.
func test_the_host_takes_one_of_two_units_an_answer_names() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	_make_both(hmain, gmain, 1, "Host Live", -20.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 20.0, 0.0)
	var c := _make_both(hmain, gmain, 2, "Partner Drop C", -48.0, 0.0, ["Ambush"], true)
	var d := _make_both(hmain, gmain, 2, "Partner Drop D", -48.0, 4.0, ["Ambush"], true)
	for main: Node in [hmain, gmain]:
		SoloHarness.start(main, [3], 1)
		SoloHarness.instant(main)
		SoloHarness.fast(main)
	AmbushFacade.set_ai_took_last(hmain, true)
	AmbushFacade.set_ambush_timeout(hmain, 5.0)

	var seen := {"cards": 0, "both_waited": false, "waited": -1.0}
	var running := [true]
	var watcher := func() -> void:
		while running[0]:
			await get_tree().process_frame
			if not is_instance_valid(gmain) or not AmbushFacade.deploy_panel_visible(gmain):
				continue
			seen["cards"] += 1
			if seen["cards"] == 1:
				while AmbushFacade.ambush_waited(hmain) < 1.0:
					await get_tree().process_frame
				for side: String in ["h", "g"]:
					(c[side] as GameUnit).models[0].node.global_position = Vector3(-14.0 * INCH, 0.0, 0.0)
					(d[side] as GameUnit).models[0].node.global_position = Vector3(-14.0 * INCH, 0.0, 6.0 * INCH)
			elif seen["cards"] == 2:
				seen["waited"] = AmbushFacade.ambush_waited(hmain)
				seen["both_waited"] = SoloController.unit_in_reserve(c["h"]) and SoloController.unit_in_reserve(d["h"])
				(d["g"] as GameUnit).models[0].node.global_position = Vector3(-48.0 * INCH, 0.0, 4.0 * INCH)   # the host still shows it
			AmbushFacade.deploy_panel_button(gmain, "Unit placed" if seen["cards"] < 3 else "None this round").pressed.emit()
			await get_tree().process_frame
	watcher.call()

	await AmbushFacade.run_arrivals(hmain, 2, {"last": 2, "passed": {}, "last_human_placer": 1})
	running[0] = false
	await E2EBoot.settle(get_tree(), 6)
	assert_bool(seen["both_waited"]).override_failure_message("the host took an answer that named two units").is_true()
	assert_str(str(hmain.battle_log.entries())).contains("only one unit arrives per turn")
	assert_float(seen["waited"]).override_failure_message("the refused answer started the clock anew").is_greater_equal(1.0)
	assert_bool(SoloController.unit_in_reserve(c["h"])).is_false()
	assert_bool(SoloController.unit_in_reserve(d["h"])).is_true()
	assert_float(absf((d["h"] as GameUnit).models[0].node.global_position.x)).override_failure_message(
		"the unit that did not arrive still stands on the host's table").is_greater(hmain.table.table_size.x * 0.3048 * 0.5)


func test_offline_solo_with_ai_on_seat_3_still_asks_human_reserves() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var hnet: WiredAmbushNet = pair["hnet"]

	# Offline solo game (NOT co-op) with NACHTMAHR on seat 3 and human on seat 1.
	hnet.active = false
	hmain.solo_coop_table = false
	hmain.solo_ai_slots = {3: true}
	_make_both(hmain, pair["gmain"], 1, "Host Live", -18.0, 0.0)
	_make_both(hmain, pair["gmain"], 3, "AI Live", 18.0, 0.0)
	var p1_drop := _make_both(hmain, pair["gmain"], 1, "Solo Drop", -48.0, 0.0, ["Ambush"], true)

	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	AmbushFacade.set_ai_took_last(hmain, false)

	_drive_panel_once(hmain, p1_drop["h"], Vector3(-12.0 * INCH, 0.0, 0.0))
	await AmbushFacade.run_arrivals(hmain, 2)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(SoloController.unit_in_reserve(p1_drop["h"])).override_failure_message(
		"offline solo game with AI on seat 3 must still ask P1 for P1's Ambush reserves").is_false()


func test_save_during_open_human_question_resumes_human_before_ai_second_drop() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var am: OPRArmyManager = hmain.opr_army_manager
	var army1 = await am.api_client._parse_tts_api_response(
		FileAccess.get_file_as_string("res://assets/tutorial/tutorial_army_p1.json"))
	army1.player_id = 1
	am.armies[1] = army1
	await am.spawn_army(army1)
	var army3 = await am.api_client._parse_tts_api_response(
		FileAccess.get_file_as_string("res://assets/tutorial/tutorial_army_p2.json"))
	army3.player_id = 3
	am.armies[3] = army3
	await am.spawn_army(army3)
	am.settle_spawn_drop()
	var p1_units: Array = am.get_game_units_for_player(1).filter(func(u: GameUnit) -> bool: return not u.is_attached())
	var p3_units: Array = am.get_game_units_for_player(3).filter(func(u: GameUnit) -> bool: return not u.is_attached())
	assert_int(p1_units.size()).is_greater_equal(3)
	assert_int(p3_units.size()).is_greater_equal(3)
	var p1_a: GameUnit = p1_units[1]
	var p2_live: GameUnit = p1_units[2]
	var ai_d: GameUnit = p3_units[1]
	var ai_e: GameUnit = p3_units[2]
	p2_live.unit_properties["player_id"] = 2
	for u_any in am.get_all_game_units():
		var gu := u_any as GameUnit
		gu.unit_properties["special_rules"] = []
		gu.unit_properties["ambush_reserve"] = false
	for i in p1_units.size():
		if p1_units[i] != p1_a:
			E2EBoot.place_unit_at(p1_units[i], Vector3(-20.0 * INCH, 0.0, float(i) * 4.0 * INCH))
	for j in p3_units.size():
		if p3_units[j] != ai_d and p3_units[j] != ai_e:
			E2EBoot.place_unit_at(p3_units[j], Vector3(20.0 * INCH, 0.0, float(j) * 4.0 * INCH))
	for res_u in [p1_a, ai_d, ai_e]:
		(res_u as GameUnit).unit_properties["special_rules"] = ["Ambush"]
		(res_u as GameUnit).unit_properties["ambush_reserve"] = true

	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	hmain.solo_controller.ambush_reserve = [ai_d, ai_e]
	am.game_phase = OPRArmyManager.GamePhase.PLAYING
	am.current_round = 2
	# Human took last activation -> AI activates next -> AI places D first, then opens human prompt with E waiting!
	AmbushFacade.set_ai_took_last(hmain, false)

	var save_path := "user://coop_2c_open_q.nml"
	var saved_now := [false]
	var running := [true]
	var watcher := func() -> void:
		while running[0]:
			await get_tree().process_frame
			if not is_instance_valid(hmain):
				return
			if not saved_now[0] and AmbushFacade.deploy_panel_visible(hmain):
				saved_now[0] = true
				# AI Drop D has landed and AI Drop E is still waiting while P1's question is open.
				assert_int(hmain.save_manager.save_game(save_path)).is_equal(OK)
				var wbtn := AmbushFacade.deploy_panel_button(hmain, "None this round")
				if wbtn != null:
					wbtn.pressed.emit()
				running[0] = false
	watcher.call()

	await AmbushFacade.run_arrivals(hmain, 2)
	running[0] = false
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(saved_now[0]).is_true()

	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(save_path))
	assert_bool(parsed is Dictionary).is_true()
	var saved_open: Dictionary = ((parsed as Dictionary).get("game_state", {}) as Dictionary).get("rule_state", {}).get("open_arrivals", {})
	assert_int(int(saved_open.get("last", 0))).override_failure_message(
		"saving during an open human question after AI's drop must keep last == 2 (AI), not 1").is_equal(2)

	# Resume through the REAL player load path (save_manager.load_game) with AI Drop E still waiting:
	# load_game restores Host Drop A and AI Drop E from the file and resumes open_arrivals automatically.
	var ai_e_id := ai_e.unit_id
	var p1_a_id := p1_a.unit_id
	var ai_still_waiting_when_human_placed := [false]
	var human_actually_placed := [false]
	var running2 := [true]
	var watcher2 := func() -> void:
		while running2[0]:
			await get_tree().process_frame
			if not is_instance_valid(hmain):
				return
			if not human_actually_placed[0] and AmbushFacade.deploy_panel_visible(hmain):
				var loaded_e: GameUnit = hmain.opr_army_manager.get_game_unit_by_id(ai_e_id)
				var loaded_a: GameUnit = hmain.opr_army_manager.get_game_unit_by_id(p1_a_id)
				if loaded_e != null and loaded_a != null:
					ai_still_waiting_when_human_placed[0] = SoloController.unit_in_reserve(loaded_e)
					E2EBoot.place_unit_at(loaded_a, Vector3(-26.0 * INCH, 0.0, -8.0 * INCH))
					var b1 := AmbushFacade.deploy_panel_button(hmain, "Unit placed")
					if b1 != null:
						human_actually_placed[0] = true
						b1.pressed.emit()
						running2[0] = false
	watcher2.call()

	# Keep the second in-process scene from clearing /root/Main/OPRArmyManager when syncing the load.
	var hnet: WiredAmbushNet = pair["hnet"]
	hnet.connected_peers = []
	assert_int(await hmain.save_manager.load_game(save_path)).is_equal(OK)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))
	for _i in 120:
		if human_actually_placed[0] and not AmbushFacade.deploy_panel_visible(hmain):
			break
		await get_tree().process_frame
	running2[0] = false
	await E2EBoot.settle(get_tree(), 6)
	var after_a: GameUnit = hmain.opr_army_manager.get_game_unit_by_id(p1_a_id)
	assert_bool(human_actually_placed[0]).override_failure_message(
		"loading the saved file must reopen the human placement prompt").is_true()
	assert_bool(ai_still_waiting_when_human_placed[0]).override_failure_message(
		"after real load_game, the human must place while AI Drop E is still waiting in reserve").is_true()
	assert_bool(after_a != null and not SoloController.unit_in_reserve(after_a)).override_failure_message(
		"Host Drop A must actually land on the table after resuming from the real save file").is_true()


func test_a_partner_whose_time_ran_out_gets_no_further_offer_in_that_round() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]

	_make_both(hmain, gmain, 1, "Host Live", -20.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 20.0, 0.0)
	var p1_a := _make_both(hmain, gmain, 1, "Host Drop A", -48.0, 0.0, ["Ambush"], true)
	var p2_c := _make_both(hmain, gmain, 2, "Partner Drop C", -48.0, 4.0, ["Ambush"], true)
	var ai_e := _make_both(hmain, gmain, 3, "AI Drop E", 48.0, 0.0, ["Ambush"], true)

	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	hmain.solo_controller.ambush_reserve = [ai_e["h"]]
	SoloHarness.start(gmain, [3], 1)
	SoloHarness.instant(gmain)
	SoloHarness.fast(gmain)
	AmbushFacade.set_ai_took_last(hmain, true)
	AmbushFacade.set_ambush_timeout(hmain, 0.25)

	# P1 clicks "None this round", P2 lets the time run out. Both are done for this round; NACHTMAHR still places its unit.
	var hnet: WiredAmbushNet = pair["hnet"]
	var p1_offers := [0]
	var running := [true]
	var driver := func() -> void:
		while running[0]:
			await get_tree().process_frame
			if is_instance_valid(hmain) and AmbushFacade.deploy_panel_visible(hmain):
				p1_offers[0] += 1
				var w1 := AmbushFacade.deploy_panel_button(hmain, "None this round")
				if w1 != null:
					w1.pressed.emit()
				await get_tree().process_frame
				await get_tree().process_frame
	driver.call()

	await AmbushFacade.run_arrivals(hmain, 2)
	running[0] = false
	await E2EBoot.settle(get_tree(), 4)
	assert_int(p1_offers[0]).override_failure_message("P1, who passed, is asked again").is_equal(1)
	assert_int(hnet.sent.filter(func(e: Dictionary) -> bool: return e.get("t") == "request_ambush_turn").size()) \
		.override_failure_message("P2, whose time ran out, is asked again in the same round").is_equal(1)
	assert_bool(SoloController.unit_in_reserve(ai_e["h"])).override_failure_message("NACHTMAHR does not place").is_false()
	assert_bool(SoloController.unit_in_reserve(p2_c["h"])).is_true()
	assert_bool(SoloController.unit_in_reserve(p1_a["h"])).is_true()
	var log_text: String = AmbushFacade.log_text(hmain)
	assert_int(log_text.count("Partner Drop C does not arrive: P2's answer did not come in time. It stays in reserve, P2 is asked again next round.")) \
		.override_failure_message(log_text).is_equal(1)


func test_round_one_missed_rapid_ambush_with_round_two_ai_reserve_ends_without_looping() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredAmbushNet = pair["hnet"]

	hmain.opr_army_manager.current_round = 1
	gmain.opr_army_manager.current_round = 1
	_make_both(hmain, gmain, 1, "Host Live", -20.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 20.0, 0.0)
	var p1_rapid := _make_both(hmain, gmain, 1, "Host Rapid", -48.0, 0.0, ["Rapid Ambush"], true)
	var p2_rapid := _make_both(hmain, gmain, 2, "Partner Rapid", -48.0, 4.0, ["Rapid Ambush"], true)
	var ai_r2 := _make_both(hmain, gmain, 3, "AI Round 2 Ambush", 48.0, 0.0, ["Ambush"], true)

	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	hmain.solo_controller.ambush_reserve = [ai_r2["h"]]
	SoloHarness.start(gmain, [3], 1)
	SoloHarness.instant(gmain)
	SoloHarness.fast(gmain)
	AmbushFacade.set_ai_took_last(hmain, true)
	AmbushFacade.set_ambush_timeout(hmain, 0.15)

	# Part A (frame-guarded so a RED loop terminates cleanly): Round 1, host passes Rapid Ambush,
	# silent P2 times out on Rapid Ambush, AI holds only round-2 Ambush -> must end after 1 offer (no loop!).
	var aborted := [false]
	var running := [true]
	var guard := func() -> void:
		var frames := 0
		while running[0]:
			await get_tree().process_frame
			frames += 1
			if not is_instance_valid(hmain):
				return
			if AmbushFacade.deploy_panel_visible(hmain):
				var w1 := AmbushFacade.deploy_panel_button(hmain, "None this round")
				if w1 != null:
					w1.pressed.emit()
			var reqs := hnet.sent.filter(func(e: Dictionary) -> bool: return e.get("t") == "request_ambush_turn").size()
			if reqs >= 2 or frames > 120:
				aborted[0] = true
				AmbushFacade.cancel_ambush(hmain)
				running[0] = false
	guard.call()

	await AmbushFacade.run_arrivals(hmain, 1)
	running[0] = false
	await E2EBoot.settle(get_tree(), 4)
	var p2_reqs := hnet.sent.filter(func(e: Dictionary) -> bool: return e.get("t") == "request_ambush_turn").size()
	assert_bool(aborted[0]).override_failure_message(
		"round-1 missed Rapid Ambush with only round-2 AI reserve must end without looping").is_false()
	assert_int(p2_reqs).override_failure_message(
		"lone human side must not be re-offered when AI placed nothing in between").is_equal(1)
	if aborted[0]:
		return   # avoid synchronous infinite loop in Part B during a RED run

	# Part B: partner is absent (disconnected) holding Rapid Ambush in round 1 with only round-2 AI reserve ->
	# ends cleanly without looping, and both Rapid Ambush and AI round-2 Ambush stay in reserve.
	hnet.peer_to_slot = {1: 1}
	hnet.sent.clear()
	var running_b := [true]
	var pass_host := func() -> void:
		while running_b[0]:
			await get_tree().process_frame
			if not is_instance_valid(hmain):
				return
			if AmbushFacade.deploy_panel_visible(hmain):
				var w1 := AmbushFacade.deploy_panel_button(hmain, "None this round")
				if w1 != null:
					w1.pressed.emit()
				running_b[0] = false
	pass_host.call()
	await AmbushFacade.run_arrivals(hmain, 1)
	running_b[0] = false
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(SoloController.unit_in_reserve(p1_rapid["h"])).is_true()
	assert_bool(SoloController.unit_in_reserve(p2_rapid["h"])).is_true()
	assert_bool(SoloController.unit_in_reserve(ai_r2["h"])).is_true()


## The partner answers in time, the message reaches the host after the limit: the unit stays in reserve at both tables and the
## partner reads why.
func test_partner_answer_after_the_limit_leaves_the_unit_in_reserve_at_both_tables() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var gnet: WiredAmbushNet = pair["gnet"]
	_make_both(hmain, gmain, 1, "Host Live", -20.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 20.0, 0.0)
	var late := _make_both(hmain, gmain, 2, "Partner Drop", -48.0, 0.0, ["Ambush"], true)
	for main: Node in [hmain, gmain]:
		SoloHarness.start(main, [3], 1)
		SoloHarness.instant(main)
		SoloHarness.fast(main)
	AmbushFacade.set_ambush_timeout(hmain, 1.0)
	gnet.under_way = "ambush_turn_done"
	_drive_panel_once(gmain, late["g"], Vector3(-12.0 * INCH, 0.0, 0.0), late["h"])
	await AmbushFacade.run_arrivals(hmain, 2)
	var answers := gnet.sent.filter(func(e: Dictionary) -> bool: return e["t"] == "ambush_turn_done")
	assert_int(answers.size()).override_failure_message("fixture: the partner did not answer").is_equal(1)
	if answers.is_empty():
		return
	AmbushFacade.deliver_command(hmain, "ambush_turn_done", answers[0]["p"], 42)
	await E2EBoot.settle(get_tree(), 4)
	for unit: GameUnit in [late["h"], late["g"]]:
		assert_bool(SoloController.unit_in_reserve(unit)).override_failure_message("the late arrival counts at one table").is_true()
		assert_bool(unit.unit_properties.has("ambush_arrived_round")).is_false()
	assert_str(WayIn.last_toast(gmain)).contains("Partner Drop does not arrive").contains("asked again next round")


## A round asks once. The partner's answer to the question of the round before comes in late, while this round's question is already open: it
## counts for nothing, and the open question decides.
func test_the_open_question_decides_not_the_late_answer_of_the_last_one(confirms: bool, test_parameters := [[true], [false]]) -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredAmbushNet = pair["hnet"]
	var gnet: WiredAmbushNet = pair["gnet"]
	_make_both(hmain, gmain, 1, "Host Live", -20.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 20.0, 0.0)
	var drop := _make_both(hmain, gmain, 2, "Partner Drop", -48.0, 0.0, ["Ambush"], true)
	for main: Node in [hmain, gmain]:
		main.opr_army_manager.current_round = 3
		SoloHarness.start(main, [3], 1)
		SoloHarness.instant(main)
		SoloHarness.fast(main)
	AmbushFacade.set_ambush_timeout(hmain, 0.6)
	gnet.under_way = "ambush_turn_done"
	_drive_panel_once(gmain, drop["g"], Vector3(-12.0 * INCH, 0.0, 0.0), drop["h"])
	await AmbushFacade.run_arrivals(hmain, 3)   # the only question of the round runs out of time
	await E2EBoot.settle(get_tree(), 4)
	var answers := gnet.sent.filter(func(e: Dictionary) -> bool: return e["t"] == "ambush_turn_done")
	assert_int(answers.size()).override_failure_message("fixture: the partner did not answer").is_equal(1)

	var asked := func() -> int:
		return hnet.sent.filter(func(e: Dictionary) -> bool: return e["t"] == "request_ambush_turn").size()
	gnet.under_way = ""
	for main: Node in [hmain, gmain]:
		main.opr_army_manager.current_round = 4
	var over := [false]
	(func() -> void:
		await AmbushFacade.run_arrivals(hmain, 4)
		over[0] = true).call()
	for _i in 600:
		if over[0] or asked.call() == 2:
			break
		await get_tree().process_frame
	assert_int(asked.call()).override_failure_message("fixture: the partner is not asked in the last round").is_equal(2)
	AmbushFacade.deliver_command(hmain, "ambush_turn_done", answers[0]["p"], 42)   # last round's answer, only now
	assert_bool(SoloController.unit_in_reserve(drop["h"])).override_failure_message("the late answer counts").is_true()
	assert_bool(over[0]).override_failure_message("the late answer ended the open question").is_false()
	assert_str(AmbushFacade.log_text(hmain)).contains("the answer came after the time limit")
	if confirms:
		await _drive_panel_once(gmain, drop["g"], Vector3(-12.0 * INCH, 0.0, 0.0), drop["h"])
	for _i in 600:
		if over[0]:
			break
		await get_tree().process_frame
	assert_bool(over[0]).is_true()
	assert_bool(SoloController.unit_in_reserve(drop["h"])).is_equal(not confirms)
	var log_text: String = AmbushFacade.log_text(hmain)
	assert_int(log_text.count("Partner Drop does not arrive: P2's answer did not come in time. It is lost, this is the last round.")) \
		.override_failure_message(log_text).is_equal(int(not confirms))


## One whole last round against the computer. The partner names two units, the host has only one of them on its table: nobody says a word about the
## other, the round offers it again and it arrives. The third is kept back and is lost: one sentence for the one unit that stays behind.
func test_a_whole_last_round_has_one_sentence_for_each_unit_left_behind() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredAmbushNet = pair["hnet"]
	_make_both(hmain, gmain, 1, "Host Live", -20.0, 0.0)
	_make_both(hmain, gmain, 3, "AI Live", 20.0, 0.0)
	var first := _make_both(hmain, gmain, 2, "Partner First", -48.0, 0.0, ["Ambush"], true)
	var second := _make_both(hmain, gmain, 2, "Partner Second", -48.0, 6.0, ["Ambush"], true)
	var third := _make_both(hmain, gmain, 2, "Partner Third", -48.0, 12.0, ["Ambush"], true)
	var ai_e := _make_both(hmain, gmain, 3, "AI Drop E", 48.0, 0.0, ["Ambush"], true)
	for main: Node in [hmain, gmain]:
		main.opr_army_manager.current_round = 4
		SoloHarness.start(main, [3], 1)
		SoloHarness.instant(main)
		SoloHarness.fast(main)
	hmain.solo_controller.ambush_reserve = [ai_e["h"]]
	AmbushFacade.set_ai_took_last(hmain, true)
	var said := []   # the log when each question goes out
	hnet.on_command_sent = func(_peer: int, type: String, _payload: Variant, _to: int) -> void:
		if type == "request_ambush_turn":
			said.append(AmbushFacade.log_text(hmain))
	((second["g"] as GameUnit).models[0] as ModelInstance).node.global_position = Vector3(-12.0, 0.0, 12.0) * INCH   # at the partner's table only
	(func() -> void:
		for turn: Array in [[first, Vector3(-12.0, 0.0, 0.0)], [second, Vector3(-12.0, 0.0, 12.0)], [null, Vector3.ZERO]]:
			for _i in 900:
				if said.size() > [first, second, null].find(turn[0]) and AmbushFacade.deploy_panel_visible(gmain):
					break
				await get_tree().process_frame
			await _drive_panel_once(gmain, turn[0]["g"] if turn[0] != null else null, turn[1] * INCH, turn[0]["h"] if turn[0] != null else null)).call()
	await AmbushFacade.run_arrivals(hmain, 4)
	assert_int(said.size()).override_failure_message("fixture: asked %d times:\n%s" % [said.size(), AmbushFacade.log_text(hmain)]).is_equal(3)
	for text: String in said:
		assert_str(text).override_failure_message("told while the arrivals still run:\n" + text).not_contains("is lost").not_contains("does not arrive")
	assert_bool(SoloController.unit_in_reserve(first["h"])).is_false()
	assert_bool(SoloController.unit_in_reserve(second["h"])).override_failure_message("the unit is not offered again").is_false()
	assert_bool(SoloController.unit_in_reserve(third["h"])).is_true()
	var log_text: String = AmbushFacade.log_text(hmain)
	assert_int(log_text.count("is lost")).override_failure_message(log_text).is_equal(1)
	assert_str(log_text).contains("Partner Third is lost, this is the last round.").not_contains("next round").not_contains("does not arrive")
