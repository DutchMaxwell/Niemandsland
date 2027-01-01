extends GdUnitTestSuite
## E2E proof for Piece 2a (co-op guided deployment for a two-human side, online guide finishing via
## host Ready + shared start_game_networked, Ready vote reset on AI seat change, and away-partner tray probe).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const DeployFacade := preload("res://test/support/coop_deploy_facade.gd")
const WayIn := preload("res://test/support/coop_wayin_facade.gd")
const RollOff := preload("res://test/support/roll_off_facade.gd")
const Sides := preload("res://test/support/deployment_sides_facade.gd")
const Redeploy := preload("res://test/support/redeploy_facade.gd")
const PRACTICE := "res://assets/tutorial/tutorial_army_p%d.json"
const SAVE := "user://resumed_coop_guide_test.nml"
const INCH := 0.0254
const RULE := "Infiltrate Aura"


class WiredNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var my_slot := 1
	var my_peer := 1
	var active := true
	var peers_by_id: Dictionary = {}   # peer_id -> WiredNet
	var visible_broadcasts: Array = []

	func is_multiplayer_active() -> bool:
		return active

	func _validate_rpc_ready(_context: String = "") -> bool:
		return active

	func _is_session_host() -> bool:
		return is_host   # not in the tree: no multiplayer to ask when a file is loaded

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append({"t": type, "p": payload, "to": target_peer})
		if type in ["coop_room_state", "coop_deploy_action", "coop_deploy_refused"]:
			for pid in peers_by_id:
				if int(pid) == my_peer or (target_peer != 0 and int(pid) != target_peer):
					continue
				var other: WiredNet = peers_by_id[pid]
				if is_instance_valid(other) and other.active:
					other.command_received.emit(type, payload, my_peer)
		return true

	func broadcast_unit_visible(gu: GameUnit, vis: bool) -> void:
		var reserve := bool(gu.unit_properties.get("ambush_reserve", false))
		visible_broadcasts.append({"uid": gu.unit_id, "vis": vis, "reserve": reserve})
		for pid in peers_by_id:
			if int(pid) != my_peer:
				var other: WiredNet = peers_by_id[pid]
				if other.army_manager != null:
					var ogu: GameUnit = other.army_manager.get_game_unit_by_id(gu.unit_id)
					if ogu != null:
						ogu.unit_properties["ambush_reserve"] = reserve

	func _remote_call(method: String, args: Array, target_peer: int = 0) -> void:
		sent.append({"t": "rpc", "m": method, "a": args, "to": target_peer})
		if method not in ["_rpc_report_ready", "_rpc_set_game_phase", "_rpc_ready_taken_back"]:
			return
		for pid in peers_by_id:
			if int(pid) == my_peer:
				continue
			if target_peer != 0 and int(pid) != target_peer:
				continue
			var other: WiredNet = peers_by_id[pid]
			other._sender_override = my_peer
			other.callv(method, args)
			other._sender_override = 0

	var _sender_override := 0

	func _get_sender() -> int:
		return _sender_override if _sender_override > 0 else super._get_sender()

	func send_game_meta(_system: String, _factions: Array) -> void:
		pass

	func push_roster_to_peer(_peer_id: int) -> void:
		pass

	func push_busy_state_to_peer(_peer_id: int) -> void:
		pass

	func sync_rulers_to_peer(_peer_id: int) -> void:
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
	var hnet: WiredNet = auto_free(WiredNet.new())
	var gnet: WiredNet = auto_free(WiredNet.new())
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
	hnet.remote_game_phase_changed.connect(hmain._on_remote_game_phase_changed)
	gnet.remote_game_phase_changed.connect(gmain._on_remote_game_phase_changed)
	DeployFacade.wire_ready_taken_back(hmain, hnet)
	DeployFacade.wire_ready_taken_back(gmain, gnet)
	DeployFacade.wire_command_received(hmain, hnet)
	DeployFacade.wire_command_received(gmain, gnet)
	hmain.network_manager = hnet
	hmain.radial_menu_controller.network_manager = hnet
	hmain.object_manager._network_manager = hnet
	gmain.network_manager = gnet
	gmain.radial_menu_controller.network_manager = gnet
	gmain.object_manager._network_manager = gnet
	hmain.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	gmain.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_tables.append({"runner": hrun, "main": hmain, "net": hnet, "real_net": hreal})
	_tables.append({"runner": grun, "main": gmain, "net": gnet, "real_net": greal})
	return {"hmain": hmain, "gmain": gmain, "hnet": hnet, "gnet": gnet, "hrun": hrun, "grun": grun}


func _make(main: Node, pid: int, uname: String, x_in: float, rules: Array = [], weapon: Dictionary = {},
		system := "gf", faction := "battle_brothers") -> GameUnit:
	var u := ParityTable._make_unit(main, {
		"player": pid, "name": uname, "models": 1, "x_in": x_in, "z_step_in": 1.2,
		"tough": 1, "quality": 4, "defense": 4, "game_system": system,
		"faction_folder": faction, "rules": rules,
	}, weapon)
	return u


func _mirror_unit(src: GameUnit, dst_main: Node, x_in: float) -> GameUnit:
	var copy := _make(dst_main, int(src.unit_properties["player_id"]), src.get_name(), x_in,
		src.unit_properties.get("special_rules", []))
	dst_main.opr_army_manager.game_units.erase(copy.unit_id)
	copy.unit_id = src.unit_id
	dst_main.opr_army_manager.game_units[copy.unit_id] = copy
	return copy


func test_guide_sees_partner_placement_scouts_and_syncs_partner_ambush_release() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]

	hmain.solo_ai_slots = {3: true}
	hmain.solo_coop_table = true
	gmain.solo_ai_slots = {3: true}
	gmain.solo_coop_table = true
	var p1_u := _make(hmain, 1, "Host Squad", -48.0)
	var p2_amb := _make(hmain, 2, "Partner Drop", -48.0, ["Ambush"])
	var p2_amb_guest := _mirror_unit(p2_amb, gmain, -48.0)
	var p2_scout := _make(hmain, 2, "Partner Scout", -48.0, ["Scout"])
	var p3_u := _make(hmain, 3, "AI Trooper", 48.0)
	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)

	await DeployFacade.begin_deploy_side(hmain, "neg_z")
	assert_bool(SoloController.unit_in_reserve(p2_amb)).override_failure_message(
		"guide side pick must set aside partner's Ambush unit in co-op").is_true()
	assert_bool(SoloController.unit_in_reserve(p2_amb_guest)).override_failure_message(
		"partner's Ambush reserve hold must travel over the wire to the guest").is_true()
	var scouts: PackedStringArray = DeployFacade.deploy_fsm(hmain).get("human_scouts", PackedStringArray())
	assert_bool(scouts.has("Partner Scout")).override_failure_message(
		"guide must include partner's Scout unit in human_scouts").is_true()

	# Partner deploys P2 Drop normally onto the table and presses "✓ Unit placed" on its own strip.
	(p2_amb.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, 0.2)
	(p2_amb_guest.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, 0.2)
	hnet.visible_broadcasts.clear()
	var placed_btn := DeployFacade.deploy_panel_button(gmain, "Unit placed")
	assert_object(placed_btn).override_failure_message("guide partner turn panel must be open").is_not_null()
	if placed_btn == null:
		return
	placed_btn.pressed.emit()
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(DeployFacade.deploy_fsm(hmain).get("human_placed", {}).has(p2_amb.unit_id)).override_failure_message(
		"guide must accept one new unit from the partner as the human side's placement").is_true()
	assert_bool(SoloController.unit_in_reserve(p2_amb)).override_failure_message(
		"partner unit deployed normally must clear its Ambush hold").is_false()
	assert_bool(SoloController.unit_in_reserve(p2_amb_guest)).override_failure_message(
		"partner Ambush release must travel over the wire to the guest").is_false()
	assert_object(p1_u).is_not_null()
	assert_object(p2_scout).is_not_null()
	assert_object(p3_u).is_not_null()


func test_online_guide_done_casts_host_ready_and_waits_for_partner() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]

	hmain.solo_ai_slots = {3: true}
	hmain.solo_coop_table = true
	gmain.solo_ai_slots = {3: true}
	gmain.solo_coop_table = true
	_make(hmain, 1, "Host Squad", 0.0)
	var g_p2 := _make(gmain, 2, "Guest Squad", -48.0)   # guest still on tray!
	var h_p2 := _make(hmain, 2, "Guest Squad", -48.0)
	_make(hmain, 3, "AI Trooper", 4.0)
	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)

	# Host starts guided deployment: real coop_room_state delivers the guide to the guest.
	DeployFacade.start_deploy_pressed(hmain)
	await E2EBoot.settle(get_tree(), 4)
	assert_str(str(DeployFacade.deploy_fsm(gmain).get("phase", ""))).override_failure_message(
		"real coop_room_state after Deploy must deliver the running guide to the guest").is_equal("rolloff")

	DeployFacade.set_deploy_fsm(hmain, {
		"phase": "main",
		"winner_is_ai": true,
		"human_out": true,
		"human_scouts": PackedStringArray(),
	})

	# Partner P2 is still on its tray: finishing the guide refuses and keeps both tables in DEPLOYMENT.
	DeployFacade.deploy_done_tail(hmain)
	await E2EBoot.settle(get_tree(), 4)
	assert_str(str(DeployFacade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"guide must stay open while partner P2 still has a unit on its tray").is_equal("main")
	assert_str(str(DeployFacade.deploy_fsm(gmain).get("phase", ""))).is_equal("main")
	assert_bool(hnet.is_local_ready()).is_false()
	assert_bool(hmain.opr_army_manager.is_deployment_phase()).override_failure_message(
		"host must stay in DEPLOYMENT while partner P2 is on tray").is_true()
	assert_bool(gmain.opr_army_manager.is_deployment_phase()).is_true()
	assert_int(DeployFacade.pending_replies(hmain)).override_failure_message(
		"NACHTMAHR must not start its opening turn before the shared start").is_equal(0)

	# Partner P2 places its unit and the guide finishes: direct shared start moves both tables to PLAYING.
	(h_p2.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, 0.25)
	(g_p2.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, 0.25)
	DeployFacade.deploy_done_tail(hmain)
	await E2EBoot.settle(get_tree(), 4)
	assert_str(str(DeployFacade.deploy_fsm(gmain).get("phase", ""))).is_equal("done")
	assert_bool(hmain.opr_army_manager.is_deployment_phase()).override_failure_message(
		"shared start must move host to PLAYING once the guide finishes").is_false()
	assert_bool(gmain.opr_army_manager.is_deployment_phase()).override_failure_message(
		"shared start must move guest to PLAYING once the guide finishes").is_false()
	var logs := "\n".join(hmain.battle_log.entries().map(func(e: Dictionary) -> String: return str(e["text"])))
	assert_str(logs).contains("NACHTMAHR won the roll-off — it takes the first turn")


## A freshly started host table in the same room: the file the first host saved is loaded into it.
func _fresh_host(gnet: WiredNet) -> Node:
	var run: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var main: Node = run.scene()
	await run.simulate_frames(4)
	var real: Node = main.network_manager
	var net: WiredNet = auto_free(WiredNet.new())
	net.is_host = true
	net.connected_peers = [42]
	net.validated_peers = {42: true}
	net.peer_to_slot = {1: 1, 42: 2}
	net.slot_to_peer = {1: 1, 2: 42}
	net.army_manager = main.opr_army_manager
	net.peers_by_id = {1: net, 42: gnet}
	gnet.peers_by_id = net.peers_by_id
	net.remote_game_phase_changed.connect(main._on_remote_game_phase_changed)
	DeployFacade.wire_ready_taken_back(main, net)
	DeployFacade.wire_command_received(main, net)
	main.network_manager = net
	main.radial_menu_controller.network_manager = net
	main.object_manager._network_manager = net
	_tables.append({"runner": run, "main": main, "net": net, "real_net": real})
	return main


## The practice army `list` for player `pid`, every model in rows on the side `z_sign`.
func _army(main: Node, pid: int, list: int) -> void:
	var am: OPRArmyManager = main.opr_army_manager
	var army = await am.api_client._parse_tts_api_response(FileAccess.get_file_as_string(PRACTICE % list))
	army.player_id = pid
	am.armies[pid] = army
	await am.spawn_army(army)


func _stand(main: Node, pid: int, first_column: int, z_sign: float) -> void:
	var units: Array = main.opr_army_manager.get_game_units_for_player(pid)
	for u in units.size():
		var models: Array = (units[u] as GameUnit).models
		for i in models.size():
			(models[i] as ModelInstance).node.global_position = Vector3(
				-0.82 + (first_column + u) * 0.22 + (i % 4) * 0.045, 0.0, z_sign * (0.40 + (i / 4) * 0.045))


func test_a_guide_saved_on_a_coop_host_resumes_on_a_fresh_table(winner_is_ai: bool, after_done: bool, test_parameters := [
	[true, false],   # saved while the sides still place
	[false, false],
	[true, true],    # saved after the host's "Done", while the partner's Ready is open
	[false, true],
]) -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	for main: Node in [hmain, gmain]:
		main.solo_ai_slots = {3: true}
		main.solo_coop_table = true
	hmain.table.setup_table(Vector2(6, 4))
	for seat: Array in [[1, 1], [2, 1], [3, 2]]:
		await _army(hmain, seat[0], seat[1])
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	DeployFacade.start_deploy_pressed(hmain)
	await E2EBoot.settle(get_tree(), 4)
	DeployFacade.deploy_fsm(hmain).merge({"phase": "side", "winner_is_ai": winner_is_ai}, true)
	await RollOff.new(hmain).begin_side(winner_is_ai)
	SoloHarness.controller(hmain).deploy_remaining()
	var side := 1.0 if SoloController.ai_deploy_edge == "neg_z" else -1.0
	_stand(hmain, 1, 0, side)
	_stand(hmain, 2, 4, side)
	DeployFacade.deploy_fsm(hmain).merge({"human_turn": true, "human_out": false}, true)
	if after_done:
		DeployFacade.press_ready(hmain)   # Start Game: the host's own seat is closed; partner seat 2 is still open
		await E2EBoot.settle(get_tree(), 6)
		assert_bool(hmain.opr_army_manager.is_deployment_phase()).is_true()
	else:
		DeployFacade.deploy_fsm(hmain)["wait_reason"] = "Waiting for Player 2 to return…"
	assert_int(hmain.save_manager.save_game(SAVE)).is_equal(OK)

	var fresh := await _fresh_host(pair["gnet"])
	SoloController.ai_deploy_edge = ""
	await SoloHarness.load_file(fresh, SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	SoloHarness.instant(fresh)
	SoloHarness.fast(fresh)
	assert_bool(DeployFacade.deploy_fsm(fresh).has("wait_reason")).override_failure_message("a stale wait").is_false()
	DeployFacade.press_ready(fresh)   # load clears prior closes; host closes its own seat again
	DeployFacade.close_seat(fresh, 2)
	await E2EBoot.settle(get_tree(), 30)
	assert_bool(fresh.opr_army_manager.is_deployment_phase()).override_failure_message("the battle did not open").is_false()
	var logs := "\n".join(fresh.battle_log.entries().map(func(e: Dictionary) -> String: return str(e["text"])))
	assert_bool(logs.contains("NACHTMAHR won the roll-off — it takes the first turn")) \
		.override_failure_message("who opens").is_equal(winner_is_ai)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


## Saved with computer units still to drop: the fresh host and the returning guest stand at the same step, and the
## computer's order stays in the file.
func test_a_coop_guide_saved_between_two_drops_goes_on() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	for main: Node in [hmain, gmain]:
		main.solo_ai_slots = {3: true}
		main.solo_coop_table = true
	hmain.table.setup_table(Vector2(6, 4))
	for seat: Array in [[1, 1], [2, 1], [3, 2]]:
		await _army(hmain, seat[0], seat[1])
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	DeployFacade.start_deploy_pressed(hmain)
	await E2EBoot.settle(get_tree(), 4)
	DeployFacade.deploy_fsm(hmain).merge({"phase": "side", "winner_is_ai": true}, true)
	await RollOff.new(hmain).begin_side(true)   # the computer drops first, then it is the players' turn
	await E2EBoot.settle(get_tree(), 6)
	var pending := SoloHarness.controller(hmain).deploy_pending()
	assert_int(pending).is_greater(0)
	var strip := RollOff.new(gmain).strip_text()
	assert_int(hmain.save_manager.save_game(SAVE)).is_equal(OK)

	DeployFacade.set_deploy_fsm(gmain, {})   # the guest was away
	var fresh := await _fresh_host(pair["gnet"])
	SoloController.ai_deploy_edge = ""
	await SoloHarness.load_file(fresh, SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	SoloHarness.instant(fresh)
	SoloHarness.fast(fresh)
	Sides.push_state_to(fresh, 42)
	await E2EBoot.settle(get_tree(), 6)
	assert_str(str(DeployFacade.deploy_fsm(gmain).get("phase", ""))).is_equal("main")
	assert_int(int(DeployFacade.deploy_fsm(gmain).get("step", -1))).is_equal(int(DeployFacade.deploy_fsm(fresh)["step"]))
	assert_str(RollOff.new(gmain).strip_text()).override_failure_message("the guest's strip").is_equal(strip)
	var side := 1.0 if SoloController.ai_deploy_edge == "neg_z" else -1.0
	var mine: GameUnit = fresh.opr_army_manager.get_game_units_for_player(1)[0]
	for i in mine.models.size():
		(mine.models[i] as ModelInstance).node.global_position = Vector3(-0.6 + (i % 5) * 0.045, 0.0, side * (0.42 + (i / 5) * 0.045))
	RollOff.new(fresh).human_done_one()
	await E2EBoot.settle(get_tree(), 6)
	assert_int(SoloHarness.controller(fresh).deploy_pending()).is_equal(pending - 1)
	var wire := var_to_str(_tables.back()["net"].sent)
	assert_str(wire).contains("coop_room_state")
	for word: String in ['"queue"', '"setup"', "scout_queue", '"occupied"']:
		assert_str(wire).override_failure_message("%s went over the wire" % word).not_contains(word)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


## The host saves with the edge taken and the aura picks open, or confirmed and not yet closed: after the load both tables show
## that edge and the edited markers, and the guest is never left waiting for picks that are made.
func test_a_coop_guide_loaded_at_the_aura_picks_shows_both_the_same_edge_and_markers(confirmed: bool, test_parameters := [[false], [true]]) -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	for main: Node in [hmain, gmain]:
		main.solo_ai_slots = {3: true}
		main.solo_coop_table = true
	hmain.table.setup_table(Vector2(6, 4))
	for seat: Array in [[1, 1], [2, 1], [3, 2]]:
		await _army(hmain, seat[0], seat[1])
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	(hmain.opr_army_manager.get_game_units_for_player(1)[0] as GameUnit).unit_properties.merge(
		{"special_rules": [RULE], "faction_folder": "dwarf_guilds", "game_system": "gff"}, true)
	SoloHarness.start(hmain, [3], 1)
	SoloHarness.fast(hmain)
	DeployFacade.start_deploy_pressed(hmain)
	await E2EBoot.settle(get_tree(), 4)
	DeployFacade.deploy_fsm(hmain).merge({"phase": "side", "winner_is_ai": false, "dice": [5, 2]}, true)
	Sides.flip_zone_colours(hmain, true)   # the players took the other zone
	RollOff.new(hmain).begin_side(true)
	await E2EBoot.settle(get_tree(), 4)
	assert_object(hmain.get_node_or_null("AuraPickPanel")).override_failure_message("fixture: no aura panel").is_not_null()
	var editor: Control = hmain.map_layout_editor
	hmain.map_layout_btn.pressed.emit()
	editor.clear_objectives_and_history()
	editor._add_objective(Vector2(20, 20))
	editor._on_close_pressed()
	await E2EBoot.settle(get_tree(), 4)
	var markers: Array = hmain.terrain_overlay.get_objectives()
	var flipped: bool = hmain.terrain_overlay.deployment_colors_flipped
	var edge := SoloController.ai_deploy_edge
	if confirmed:
		_aura_press(hmain, "Confirm")
		await E2EBoot.settle(get_tree(), 4)
	assert_int(hmain.save_manager.save_game(SAVE)).is_equal(OK)

	DeployFacade.set_deploy_fsm(gmain, {})   # the guest was away
	var fresh := await _fresh_host(pair["gnet"])
	SoloController.ai_deploy_edge = ""
	await SoloHarness.load_file(fresh, SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	Sides.push_state_to(fresh, 42)
	await E2EBoot.settle(get_tree(), 6)
	assert_str(SoloController.ai_deploy_edge).is_equal(edge)
	for main: Node in [fresh, gmain]:
		assert_array(main.terrain_overlay.get_objectives()).is_equal(markers)
		assert_bool(main.terrain_overlay.deployment_colors_flipped).is_equal(flipped)
	if confirmed:
		assert_object(fresh.get_node_or_null("AuraPickPanel")).override_failure_message("the picks are made").is_null()
		assert_object(DeployFacade.deploy_panel_button(gmain, "Unit placed")).override_failure_message(
			"the guest's buttons: %s" % RollOff.new(gmain).strip_text()).is_not_null()
		assert_str(var_to_str(_tables.back()["net"].sent)).override_failure_message("a waiting prompt after the load").not_contains(
			"Waiting for the aura picks")
	else:
		assert_object(fresh.get_node_or_null("AuraPickPanel")).override_failure_message("the host's open picks").is_not_null()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


## A co-op guide counts the answers by side. With a person on the computer's seat the loaded table is no co-op any more and
## the same numbers would mean seats: the answers are not taken over, the questions are asked again.
func test_a_coop_guides_answers_are_not_taken_over_with_a_person_on_the_computers_seat() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	for main: Node in [hmain, gmain]:
		main.solo_ai_slots = {3: true}
		main.solo_coop_table = true
	hmain.table.setup_table(Vector2(6, 4))
	for seat: Array in [[1, 1], [2, 1], [3, 2]]:
		await _army(hmain, seat[0], seat[1])
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	DeployFacade.start_deploy_pressed(hmain)
	await E2EBoot.settle(get_tree(), 4)
	DeployFacade.deploy_fsm(hmain).merge({"phase": "side", "winner_is_ai": true}, true)
	await RollOff.new(hmain).begin_side(true)
	await E2EBoot.settle(get_tree(), 6)
	var moved: GameUnit = hmain.opr_army_manager.get_game_units_for_player(2)[0]
	Redeploy.set_answers(hmain, [[1, moved.unit_id]])   # the players' side has used one
	assert_int(hmain.save_manager.save_game(SAVE)).is_equal(OK)

	var fresh := await _fresh_host(pair["gnet"])
	var net: WiredNet = _tables.back()["net"]
	net.connected_peers = [42, 43]
	net.peer_to_slot[43] = 3
	net.slot_to_peer[3] = 43
	await SoloHarness.load_file(fresh, SAVE)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	assert_dict(fresh.solo_ai_slots).override_failure_message("fixture: a person holds seat 3").is_empty()
	assert_array(Redeploy.answers(fresh)).is_empty()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func test_changing_ai_seat_during_deployment_resets_stale_ready_votes() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	var gnet: WiredNet = pair["gnet"]

	_make(hmain, 1, "Host Squad", 0.0)
	_make(gmain, 2, "Guest Squad", 0.0)
	var p3_u := _make(hmain, 3, "P3 Unit", 8.0)

	# Both peers have already imported armies (host #3, guest #7) and host has an in-flight stream #4.
	hnet._my_army = 3
	hnet.armies_here = {1: 3, 2: 7}
	hnet._armies_out = {4: true}
	gnet._my_army = 7

	# Guest votes Ready before the host toggles the computer seat.
	DeployFacade.press_ready(gmain)
	assert_bool(gnet.is_local_ready()).is_true()
	assert_bool(hnet.is_slot_ready(2)).is_true()

	# Host ticks "AI plays P3" during deployment: Ready votes go back via _take_back_ready,
	# while armies_here, _my_army, and _armies_out stay intact on both peers!
	DeployFacade.toggle_ai_seat(hmain, true, 3)
	assert_bool(hnet.is_slot_ready(2)).override_failure_message(
		"changing an AI seat during deployment must clear host's ready roster").is_false()
	assert_bool(gnet.is_local_ready()).override_failure_message(
		"host taking back Ready must clear guest's local Ready via _rpc_ready_taken_back").is_false()
	assert_int(int(hnet.armies_here.get(2, 0))).override_failure_message(
		"seat-change vote reset must NOT erase host's armies_here").is_equal(7)
	assert_bool(hnet._armies_out.has(4)).override_failure_message(
		"seat-change vote reset must NOT stop in-flight army transfers").is_true()
	assert_int(int(gnet._my_army)).override_failure_message(
		"seat-change vote reset must NOT erase guest's _my_army").is_equal(7)
	assert_str(DeployFacade.ready_asked_again(gmain)).is_equal(
		"The table has changed. Press Ready again.")

	var sync_msgs := hnet.sent.filter(func(e: Dictionary) -> bool: return str(e["t"]) == "sync_ai_slots")
	assert_int(sync_msgs.size()).is_equal(1)
	if not sync_msgs.is_empty():
		await DeployFacade.deliver_command(gmain, "sync_ai_slots", sync_msgs[0]["p"], 1)
	assert_int(int(gnet._my_army)).override_failure_message(
		"receiving sync_ai_slots must NOT erase guest's _my_army").is_equal(7)

	# Ready without Deploy is refused at both tables while a computer seat is set, and nothing starts.
	DeployFacade.press_ready(gmain)
	assert_str(DeployFacade.last_toast(gmain)).contains("The host presses Deploy first")
	assert_bool(gnet.is_local_ready()).is_false()
	assert_bool(hnet.is_slot_ready(2)).is_false()
	assert_bool(hmain.opr_army_manager.is_deployment_phase()).is_true()
	DeployFacade.press_ready(hmain)
	assert_str(DeployFacade.last_toast(hmain)).contains("The host presses Deploy first")
	assert_bool(hnet.is_local_ready()).is_false()
	assert_bool(hmain.opr_army_manager.is_deployment_phase()).is_true()

	# Unticking the AI seat keeps army numbers intact so guest Ready matches host's armies_here without re-importing.
	hnet.sent.clear()
	DeployFacade.toggle_ai_seat(hmain, false, 3)
	var untick_msgs := hnet.sent.filter(func(e: Dictionary) -> bool: return str(e["t"]) == "sync_ai_slots")
	if not untick_msgs.is_empty():
		await DeployFacade.deliver_command(gmain, "sync_ai_slots", untick_msgs[0]["p"], 1)
	DeployFacade.press_ready(gmain)
	assert_bool(hnet.is_slot_ready(2)).override_failure_message(
		"guest's new Ready after seat switch must match host's armies_here without re-importing").is_true()
	assert_bool(hmain.opr_army_manager.is_deployment_phase()).override_failure_message(
		"battle must stay in DEPLOYMENT until host also votes Ready").is_true()

	# Re-tick AI seat 3 (clears guest's Ready again), then run guided deployment through to direct battle start.
	hnet.sent.clear()
	DeployFacade.toggle_ai_seat(hmain, true, 3)
	assert_bool(hnet.is_slot_ready(2)).is_false()
	var retick_msgs := hnet.sent.filter(func(e: Dictionary) -> bool: return str(e["t"]) == "sync_ai_slots")
	if not retick_msgs.is_empty():
		await DeployFacade.deliver_command(gmain, "sync_ai_slots", retick_msgs[0]["p"], 1)
	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	DeployFacade.start_deploy_pressed(hmain)
	await E2EBoot.settle(get_tree(), 4)
	assert_str(str(DeployFacade.deploy_fsm(gmain).get("phase", ""))).is_equal("rolloff")
	DeployFacade.deploy_done_tail(hmain)
	await E2EBoot.settle(get_tree(), 4)
	assert_str(str(DeployFacade.deploy_fsm(gmain).get("phase", ""))).is_equal("done")
	assert_bool(hmain.opr_army_manager.is_deployment_phase()).override_failure_message(
		"battle must start on host once the guided deployment finishes").is_false()
	assert_bool(gmain.opr_army_manager.is_deployment_phase()).override_failure_message(
		"battle must start on guest once the guided deployment finishes").is_false()
	assert_object(p3_u).is_not_null()


func test_away_partner_tray_off_field_and_table_edge_control() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]

	hmain.solo_ai_slots = {3: true}
	hmain.solo_coop_table = true
	var p1_u := _make(hmain, 1, "Host Trooper", -8.0)
	var p2_tray := _make(hmain, 2, "Away Partner Tray", 0.0)
	var edge_ctrl := _make(hmain, 2, "Dragged Past Edge", 0.0)
	var p3_ai := _make(hmain, 3, "AI Trooper", 8.0)
	SoloHarness.start(hmain, [3], 1)

	# Create P2's actual army tray and place the away partner's unit squarely on it.
	var tray: Node3D = hmain.opr_army_manager._create_army_tray(2, "Partner Army", Color.RED)
	(p2_tray.models[0] as ModelInstance).node.global_position = tray.global_position
	# Control: drag a unit past the +Z table edge where there is NO army tray.
	var trect: Rect2 = hmain._table_rect()
	(edge_ctrl.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, trect.end.y + 0.15)

	# During DEPLOYMENT, tray units are not hidden by the in-play tray check.
	assert_bool(SoloController.off_field(p2_tray)).override_failure_message(
		"tray check applies only while the battle is in PLAYING phase").is_false()

	# Flip to PLAYING: tray unit is off-field (dormant, not eligible, NOT marked Ambush reserve);
	# control unit dragged past the table edge stays live on the field!
	hmain.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(SoloController.off_field(p2_tray)).override_failure_message(
		"away partner unit on army tray must be off_field in PLAYING").is_true()
	assert_bool(SoloController.unit_in_reserve(p2_tray)).override_failure_message(
		"tray unit must NOT be marked as Ambush reserve").is_false()
	assert_bool(hmain.solo_controller.eligible_units_for(2).has(p2_tray)).override_failure_message(
		"away partner unit on tray must be passed over until placed on the table").is_false()
	assert_bool(SoloController.off_field(edge_ctrl)).override_failure_message(
		"control: unit dragged past the table edge (not on a tray) must stay on the field").is_false()

	var snap: Dictionary = BattleSim.capture(hmain.opr_army_manager, Callable(), Callable(), 1, 4,
		Callable(), Callable(), Callable(), 0, null, true, [3])
	var tray_du: Dictionary = (snap["units"] as Dictionary).get(p2_tray.unit_id, {})
	var edge_du: Dictionary = (snap["units"] as Dictionary).get(edge_ctrl.unit_id, {})
	assert_bool(bool(tray_du.get("dormant", false))).override_failure_message(
		"BattleSim.capture must mark tray unit dormant").is_true()
	assert_int(int(tray_du.get("alive", -1))).is_equal(0)
	assert_bool(bool(edge_du.get("dormant", false))).override_failure_message(
		"control: unit dragged past table edge must NOT be dormant in BattleSim.capture").is_false()
	assert_int(int(edge_du.get("alive", -1))).is_equal(1)

	# When the away partner returns and moves the unit onto the table, it immediately becomes live.
	(p2_tray.models[0] as ModelInstance).node.global_position = Vector3(-4.0 * INCH, 0.0, 0.0)
	assert_bool(SoloController.off_field(p2_tray)).is_false()
	var snap_back: Dictionary = BattleSim.capture(hmain.opr_army_manager, Callable(), Callable(), 1, 4,
		Callable(), Callable(), Callable(), 0, null, true, [3])
	var back_du: Dictionary = (snap_back["units"] as Dictionary).get(p2_tray.unit_id, {})
	assert_bool(bool(back_du.get("dormant", false))).is_false()
	assert_int(int(back_du.get("alive", -1))).is_equal(1)
	assert_object(p1_u).is_not_null()
	assert_object(p3_ai).is_not_null()


func test_online_host_f11_in_deployment_keeps_phase_and_guide_unchanged() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]

	hmain.solo_ai_slots = {3: true}
	hmain.solo_coop_table = true
	gmain.solo_ai_slots = {3: true}
	gmain.solo_coop_table = true
	_make(hmain, 1, "Host Trooper", -6.0)
	_make(gmain, 2, "Guest Tray Squad", -48.0)
	_make(hmain, 2, "Guest Tray Squad", -48.0)
	var ai_u := _make(hmain, 3, "AI Trooper", 6.0)
	SoloHarness.start(hmain, [3], 1)
	SoloHarness.instant(hmain)
	SoloHarness.fast(hmain)
	DeployFacade.set_deploy_fsm(hmain, {
		"phase": "main",
		"winner_is_ai": false,
		"human_turn": true,
		"human_out": false,
		"human_scouts": PackedStringArray(),
	})
	var pos_before: Vector3 = (ai_u.models[0] as ModelInstance).node.global_position

	await DeployFacade.press_f11(hmain)
	await E2EBoot.settle(get_tree(), 4)
	assert_str(DeployFacade.last_toast(hmain)).contains("Finish the current deployment step first.")
	assert_bool(hmain.opr_army_manager.is_deployment_phase()).override_failure_message(
		"host F11 in online deployment must keep host in DEPLOYMENT").is_true()
	assert_bool(gmain.opr_army_manager.is_deployment_phase()).override_failure_message(
		"host F11 in online deployment must keep guest in DEPLOYMENT").is_true()
	assert_str(str(DeployFacade.deploy_fsm(hmain).get("phase", ""))).is_equal("main")
	assert_bool(bool(DeployFacade.deploy_fsm(hmain).get("human_turn", false))).is_true()
	assert_bool(ai_u.is_activated).is_false()
	assert_vector((ai_u.models[0] as ModelInstance).node.global_position).is_equal(pos_before)


func _aura_pick(main: Node, unit: GameUnit) -> void:
	var panel := main.get_node_or_null("AuraPickPanel")
	assert_object(panel).override_failure_message("no aura panel").is_not_null()
	if panel == null:
		return
	for row in panel.get_node("%Rows").get_children():
		if row.get_meta("unit_id", "") == unit.unit_id:
			row.pressed.emit()
			return
	fail("no aura row for %s" % unit.get_name())


func _aura_press(main: Node, button: String) -> void:
	var panel := main.get_node_or_null("AuraPickPanel")
	assert_object(panel).override_failure_message("no aura panel").is_not_null()
	if panel == null:
		return
	var b: Button = panel.get_node("%" + button)
	b.pressed.emit()


## Guided co-op in stored Manual: the computer wins the roll-off, the host's aura card must stay
## open when P2 reconnects (repeating Manual), and Continue then lets the waiting guided deployment
## leave the side phase for main.
func test_reconnect_keeps_the_open_aura_card_and_guided_coop_deploy_goes_on(timeout := 180000) -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]
	var hnet: WiredNet = pair["hnet"]
	hmain.solo_ai_slots = {3: true}
	hmain.solo_coop_table = true
	gmain.solo_ai_slots = {3: true}
	gmain.solo_coop_table = true
	var bearer := _make(hmain, 1, "P1 Bearer", 0.0, [RULE], {}, "gff", "dwarf_guilds")
	var veteran := _make(hmain, 1, "P1 Veteran", 8.0, [], {}, "gff", "dwarf_guilds")
	_make(hmain, 2, "P2 Squad", -48.0)
	_make(hmain, 3, "AI Trooper", 48.0)
	SoloHarness.start(hmain, [3], 1)
	SoloHarness.fast(hmain)
	assert_int(hmain.opr_army_manager.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
	var epoch_before := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 197

	DeployFacade.start_deploy_side(hmain, "neg_z")
	await E2EBoot.settle(get_tree(), 4)
	assert_str(str(DeployFacade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"the computer did not win the guided roll-off into the side phase").is_equal("side")
	var card := hmain.get_node_or_null("AuraPickPanel")
	assert_object(card).override_failure_message("the P1 aura card did not open").is_not_null()
	if card == null:
		AiActRecorder.rules_epoch = epoch_before
		return

	hnet._rejoined_peers[42] = true
	hnet.validated_peers[42] = true
	WayIn.peer_version_validated(hmain, 42)
	await E2EBoot.settle(get_tree(), 4)
	assert_int(hmain.opr_army_manager.rules_automation).override_failure_message(
		"the reconnect did not repeat the stored Manual level").is_equal(RulesAutomation.Level.MANUAL)
	assert_object(hmain.get_node_or_null("AuraPickPanel")).override_failure_message(
		"the card closed under the repeated Manual state").is_same(card)

	SoloHarness.instant(hmain)
	_aura_pick(hmain, veteran)
	_aura_press(hmain, "Confirm")
	_aura_press(hmain, "Continue")
	await E2EBoot.settle(get_tree(), 4)
	assert_str(str(DeployFacade.deploy_fsm(hmain).get("phase", ""))).override_failure_message(
		"guided deployment did not go on after Continue").is_equal("main")
	assert_bool(hmain.opr_army_manager.is_deployment_phase()).is_true()
	assert_object(hmain.opr_army_manager.get_game_unit_by_id(bearer.unit_id)).is_not_null()
	AiActRecorder.rules_epoch = epoch_before


func test_online_guest_f11_in_play_does_nothing() -> void:
	var pair := await _boot_pair()
	var hmain: Node = pair["hmain"]
	var gmain: Node = pair["gmain"]

	hmain.solo_ai_slots = {3: true}
	hmain.solo_coop_table = true
	gmain.solo_ai_slots = {3: true}
	gmain.solo_coop_table = true
	hmain.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	gmain.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	_make(gmain, 1, "Host Trooper", -8.0)
	_make(gmain, 2, "Guest Trooper", -6.0)
	var g_ai := _make(gmain, 3, "AI Trooper", 8.0)
	SoloHarness.start(gmain, [3], 1)
	SoloHarness.instant(gmain)
	SoloHarness.fast(gmain)
	var pos_before: Vector3 = (g_ai.models[0] as ModelInstance).node.global_position

	await DeployFacade.press_f11(gmain)
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(g_ai.is_activated).override_failure_message(
		"guest F11 in play must not activate any computer unit").is_false()
	assert_vector((g_ai.models[0] as ModelInstance).node.global_position).override_failure_message(
		"guest F11 in play must not move any computer unit").is_equal(pos_before)
