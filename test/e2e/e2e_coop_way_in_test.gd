extends GdUnitTestSuite
## E2E proof for co-op entry ("The way in"): host seat 3 in Import OPR Army and Opponent,
## Start Deployment visibility + seat-3 deploy_turn without crashing, Ready refusing AI on tray,
## and off-table Ambush units marked as reserves for both humans and NACHTMAHR.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const WayIn := preload("res://test/support/coop_wayin_facade.gd")
const FLOW := preload("res://test/support/army_import_flow.gd")


class FakeNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var my_slot := 1
	var my_peer := 1
	var active := true
	var human_slots: Array[int] = [1, 2]
	var local_ready := false
	var visible_broadcasts: Array = []
	var log_broadcasts: Array = []
	var busy_history: Array[bool] = []
	var hold_army_broadcast := false
	var broadcast_started := false
	var header_before_unbusy := false
	signal resume_army_broadcast

	func is_multiplayer_active() -> bool:
		return active

	func _validate_rpc_ready(_context: String = "") -> bool:
		return active

	func slot_has_human_peer(slot: int) -> bool:
		return human_slots.has(slot)

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func is_local_ready() -> bool:
		return local_ready

	func set_local_ready(ready: bool) -> void:
		local_ready = ready

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append({"t": type, "p": payload, "to": target_peer})
		return true

	func broadcast_unit_visible(gu: GameUnit, vis: bool) -> void:
		visible_broadcasts.append({"uid": gu.unit_id, "vis": vis, "reserve": bool(gu.unit_properties.get("ambush_reserve", false))})

	func broadcast_log_event(category: int, text: String, ai: bool = false, detail: String = "") -> void:
		log_broadcasts.append({"category": category, "text": text, "ai": ai, "detail": detail})

	func _remote_call(method: String, args: Array, target_peer: int = 0) -> void:
		sent.append({"t": "rpc", "m": method, "a": args, "to": target_peer})

	func sync_rulers_to_peer(_peer_id: int) -> void:
		pass

	func push_roster_to_peer(_peer_id: int) -> void:
		pass

	func push_busy_state_to_peer(_peer_id: int) -> void:
		pass

	func broadcast_biome(_biome: String) -> void:
		pass

	func broadcast_table_settings(_settings: Dictionary, _target_peer: int = 0) -> void:
		pass

	func broadcast_peer_busy(busy: bool) -> void:
		busy_history.append(busy)
		if busy:
			busy_remote_peers[my_peer] = true
		else:
			if broadcast_started:
				header_before_unbusy = true
			busy_remote_peers.erase(my_peer)

	func broadcast_army_batched(_units: Array[Dictionary], _objs: Array[Array],
			_player_id: int, _army_name: String, _rule_descs: Dictionary = {}) -> void:
		broadcast_started = true
		if hold_army_broadcast:
			await resume_army_broadcast


class StubLists extends AiLists:
	func manifest() -> Dictionary:
		return {
			"gf_battle_brothers": {
				"name": "Battle Brothers",
				"lists": [{"points": 1000, "file": "gf_battle_brothers_1000.json"}],
			},
		}


var _runner: GdUnitSceneRunner
var _main: Node
var _real_net: Node
var _fake: FakeNet
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	_fake = auto_free(FakeNet.new())
	_fake.is_host = true
	_fake.army_manager = _main.opr_army_manager
	_main.network_manager = _fake
	_main.radial_menu_controller.network_manager = _fake
	_main.object_manager._network_manager = _fake


func after_test() -> void:
	TableOpponentLayer.lists_override = null
	if is_instance_valid(_main):
		CoreActivation.reset_all(_main)
		_main.network_manager = _real_net
		_main.radial_menu_controller.network_manager = _real_net
		_main.object_manager._network_manager = _real_net
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func test_host_import_dialog_offers_third_seat_in_two_human_room() -> void:
	# Offline: third seat stays hidden.
	_fake.active = false
	await WayIn.open_import(_main)
	var segs: Node = _main.opr_import_dialog.player_option.get_parent().get_node("PlayerSegments")
	assert_bool((segs.get_child(2) as Button).visible).is_false()
	_main.opr_import_dialog.hide()

	# Host of a two-human room: third seat is shown in the same segment row and selectable.
	_fake.active = true
	_fake.is_host = true
	_fake.human_slots = [1, 2]
	await WayIn.open_import(_main)
	assert_bool((segs.get_child(2) as Button).visible).override_failure_message(
		"host in a two-human room must see Player 3 (Green) in Import OPR Army").is_true()
	assert_str(_main.opr_import_dialog.ai_check.text).is_equal("AI-controlled (Solo)")
	(segs.get_child(2) as Button).pressed.emit()
	assert_int(_main.opr_import_dialog.player_option.get_selected_id()).is_equal(3)
	assert_str(_main.opr_import_dialog.ai_check.text).override_failure_message(
		"with co-op Player 3 chosen, the box must say AI-controlled (not Solo)").is_equal("AI-controlled")
	(segs.get_child(0) as Button).pressed.emit()
	assert_str(_main.opr_import_dialog.ai_check.text).is_equal("AI-controlled (Solo)")
	_main.opr_import_dialog.hide()

	# Guest in the same room: third seat stays hidden.
	_fake.is_host = false
	_fake.my_slot = 2
	await WayIn.open_import(_main)
	assert_bool((segs.get_child(2) as Button).visible).is_false()
	_main.opr_import_dialog.hide()


func test_host_opponent_window_offers_and_selects_third_seat_in_two_human_room() -> void:
	var model := SetupOpponent.new()
	model.choose_seat(3)
	assert_int(model.seat).override_failure_message("SetupOpponent must accept seat 3").is_equal(3)

	TableOpponentLayer.lists_override = auto_free(StubLists.new())
	_fake.active = true
	_fake.is_host = true
	_fake.human_slots = [1, 2]
	var layer := TableOpponentLayer.open(_main)
	await _runner.simulate_frames(4)
	var seat_opt := layer.page.find_child("Seat", true, false) as OptionButton
	assert_object(seat_opt).is_not_null()
	var idx3 := seat_opt.get_item_index(3)
	assert_int(idx3).override_failure_message(
		"Opponent window must offer Player 3 (Green) in AI PLAYS AS for host in a 2-human room").is_greater_equal(0)
	assert_bool(seat_opt.is_item_disabled(idx3)).is_false()
	assert_bool(seat_opt.is_item_disabled(seat_opt.get_item_index(1))).is_true()
	assert_bool(seat_opt.is_item_disabled(seat_opt.get_item_index(2))).is_true()
	assert_int(layer.opponent.seat).is_equal(3)
	assert_int(int(layer.opponent.choice().get("slot", 0))).is_equal(3)
	var labels := layer.page.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)
	assert_array(labels).contains(["Together against NACHTMAHR",
		"You and the other player share one side. The computer opponent builds its own list and plays by the rules."])
	layer.queue_free()
	await _runner.simulate_frames(2)


func _make(pid: int, uname: String, x_in: float, rules: Array = []) -> GameUnit:
	return ParityTable._make_unit(_main, {
		"player": pid, "name": uname, "models": 1, "x_in": x_in, "z_step_in": 1.2,
		"tough": 1, "quality": 4, "defense": 4, "game_system": "gf",
		"faction_folder": "battle_brothers", "rules": rules,
	}, {})


func test_start_deployment_visible_and_deploy_ask_works_for_seat_3() -> void:
	for pid in [1, 2, 3]:
		var army := OPRApiClient.OPRArmy.new()
		army.name = "Army P%d" % pid
		army.player_id = pid
		army.game_system_abbrev = "gf"
		_main.opr_army_manager.armies[pid] = army
	_make(1, "Host Squad", 0.0)
	_make(2, "Guest Squad", 4.0)
	_make(3, "AI Squad", 8.0)
	_main.solo_ai_slots = {3: true}
	_fake.active = true
	_fake.is_host = true
	WayIn.refresh_solo_panel(_main)
	var btn := WayIn.find_start_deployment_button(_main)
	assert_object(btn).is_not_null()
	if btn != null:
		assert_bool(btn.visible).override_failure_message(
			"Start Deployment must be visible to the host when NACHTMAHR has a seat online").is_true()

	# Guest must still keep Start Deployment hidden.
	_fake.is_host = false
	WayIn.refresh_solo_panel(_main)
	var gbtn := WayIn.find_start_deployment_button(_main)
	assert_bool(gbtn != null and gbtn.visible).is_false()

	# _solo_deploy_ask must not crash when solo_controller.ai_slot == 3.
	_fake.is_host = true
	SoloHarness.start(_main, [3], 1)
	var step := WayIn.deploy_ask(_main, 0, true)
	assert_bool(step.is_empty()).override_failure_message(
		"deploy_turn must succeed when NACHTMAHR sits in seat 3").is_false()
	assert_str(str(step.get("stage", ""))).is_equal("main")


func test_ready_refuses_ai_on_tray_and_accepts_once_deployed() -> void:
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_fake.active = true
	_fake.is_host = true
	_fake.my_slot = 1
	_fake.human_slots = [1, 2]
	_main.solo_ai_slots = {3: true}
	var host_u := _make(1, "Host Rifle", 0.0)
	var ai_u := _make(3, "AI Trooper", 48.0)

	# Ready without Deploy is refused with the Deploy-first guidance.
	WayIn.press_ready(_main)
	assert_bool(_fake.local_ready).is_false()
	assert_str(WayIn.last_toast(_main)).contains("The host presses Deploy first")

	# After guided deployment reaches done, AI Trooper still on P3's tray must still refuse Ready.
	SoloHarness.start(_main, [3], 1)
	WayIn.set_deploy_fsm(_main, {"phase": "done", "winner_is_ai": false, "human_out": true, "human_scouts": PackedStringArray()})
	WayIn.press_ready(_main)
	assert_bool(_fake.local_ready).override_failure_message(
		"Ready must be refused while NACHTMAHR still has non-Ambush units on its tray").is_false()

	# Move AI Trooper onto the table: Ready succeeds.
	(ai_u.models[0] as ModelInstance).node.global_position = Vector3(0.2, 0.0, 0.2)
	WayIn.press_ready(_main)
	assert_bool(_fake.local_ready).is_true()
	assert_object(host_u).is_not_null()


func test_third_seat_offer_rechecked_on_accept_refuses_when_partner_left() -> void:
	_fake.active = true
	_fake.is_host = true
	_fake.my_slot = 1
	_fake.human_slots = [1, 2]

	# (a) Host opens Import OPR Army while both humans are seated (seat 3 offered & picked),
	# then partner P2 leaves before the host accepts.
	await WayIn.open_import(_main)
	var segs: Node = _main.opr_import_dialog.player_option.get_parent().get_node("PlayerSegments")
	assert_bool((segs.get_child(2) as Button).visible).is_true()
	(segs.get_child(2) as Button).pressed.emit()
	_fake.human_slots = [1]
	var dummy_army := OPRApiClient.OPRArmy.new()
	dummy_army.name = "Late Co-op Army"
	dummy_army.player_id = 3
	dummy_army.game_system_abbrev = "gf"
	await WayIn.import_army(_main, dummy_army, 3, true)
	assert_bool(_main.opr_army_manager.armies.has(3)).override_failure_message(
		"accepting seat 3 import after partner left must be refused").is_false()
	assert_bool(_main.solo_ai_slots.has(3)).is_false()
	assert_str(WayIn.last_toast(_main)).contains("Player 3")
	_main.opr_import_dialog.hide()

	# (b) Host opens Opponent window while both humans are seated (seat 3 chosen),
	# then partner P2 leaves before the host confirms.
	TableOpponentLayer.lists_override = auto_free(StubLists.new())
	_fake.human_slots = [1, 2]
	var layer := TableOpponentLayer.open(_main)
	await _runner.simulate_frames(4)
	assert_int(layer.opponent.seat).is_equal(3)
	_fake.human_slots = [1]
	await WayIn.load_ai_opponent(_main, "gf_battle_brothers_1000.json", 3, "Battle Brothers 1000")
	assert_bool(_main.opr_army_manager.armies.has(3)).override_failure_message(
		"accepting Opponent seat 3 after partner left must be refused").is_false()
	assert_bool(_main.solo_ai_slots.has(3)).is_false()
	assert_str(WayIn.last_toast(_main)).contains("Player 3")
	layer.queue_free()
	await _runner.simulate_frames(2)


func test_coop_guide_panel_and_shared_log_speak_of_side() -> void:
	_fake.active = true
	_fake.is_host = true
	_fake.human_slots = [1, 2]
	_main.solo_ai_slots = {3: true}
	_main.solo_coop_table = true
	_make(1, "Host Squad", -48.0)
	_make(2, "Guest Squad", -48.0)
	var ai_u := _make(3, "AI Squad", 48.0)
	SoloHarness.start(_main, [3], 1)

	# Co-op with AI units still left: panel speaks of the side and logs a shared line for partner.
	WayIn.set_deploy_queue(_main, [ai_u])
	_fake.log_broadcasts.clear()
	WayIn.show_human_deploy_turn(_main, true)
	var text_turn := WayIn.deploy_panel_text(_main)
	assert_str(text_turn).contains("Your side's turn: one of you places one unit, then hand over.")
	var shared_turn := "\n".join(_fake.log_broadcasts.map(func(e: Dictionary) -> String: return str(e["text"])))
	assert_str(shared_turn).override_failure_message(
		"partner must receive a shared battle-log line saying it is the human side's turn").contains(
		"Your side's turn: one of you places one unit, then hand over.")

	# Co-op when NACHTMAHR is done: panel speaks of the side's remaining units and logs shared line.
	WayIn.set_deploy_queue(_main, [])
	_fake.log_broadcasts.clear()
	WayIn.show_human_deploy_turn(_main, true)
	var text_done := WayIn.deploy_panel_text(_main)
	assert_str(text_done).contains("NACHTMAHR is done. Place your side's remaining units, then close the phase.")
	var shared_done := "\n".join(_fake.log_broadcasts.map(func(e: Dictionary) -> String: return str(e["text"])))
	assert_str(shared_done).contains("NACHTMAHR is done. Place your side's remaining units, then close the phase.")

	# Control (outside co-op): original single-person wording stays intact.
	_main.solo_coop_table = false
	WayIn.set_deploy_queue(_main, [ai_u])
	WayIn.show_human_deploy_turn(_main, true)
	assert_str(WayIn.deploy_panel_text(_main)).contains("Your turn: place one unit on your side, then hand over.")
	WayIn.set_deploy_queue(_main, [])
	WayIn.show_human_deploy_turn(_main, true)
	assert_str(WayIn.deploy_panel_text(_main)).contains("NACHTMAHR is done — place your remaining units.")


func test_coop_offer_hidden_and_refused_when_ai_already_holds_seat_1_or_2() -> void:
	_fake.active = true
	_fake.is_host = true
	_fake.my_slot = 1
	_fake.human_slots = [1, 2]
	_main.solo_ai_slots = {1: true}   # left over from offline AI on P1

	await WayIn.open_import(_main)
	var segs: Node = _main.opr_import_dialog.player_option.get_parent().get_node("PlayerSegments")
	assert_bool((segs.get_child(2) as Button).visible).override_failure_message(
		"seat 3 must not be offered in Import when AI already holds seat 1").is_false()
	_main.opr_import_dialog.hide()

	TableOpponentLayer.lists_override = auto_free(StubLists.new())
	var layer := TableOpponentLayer.open(_main)
	await _runner.simulate_frames(4)
	var seat_opt := layer.page.find_child("Seat", true, false) as OptionButton
	assert_int(seat_opt.get_item_index(3)).override_failure_message(
		"seat 3 must not be offered in Opponent when AI already holds seat 1").is_equal(-1)
	layer.queue_free()
	await _runner.simulate_frames(2)

	var dummy := OPRApiClient.OPRArmy.new()
	dummy.name = "Late Seat 3"
	dummy.player_id = 3
	dummy.game_system_abbrev = "gf"
	await WayIn.import_army(_main, dummy, 3, true)
	assert_bool(_main.opr_army_manager.armies.has(3)).override_failure_message(
		"accepting seat 3 import must be refused when AI holds seat 1").is_false()
	assert_str(WayIn.last_toast(_main)).contains("Player 3")


func test_third_person_join_and_returning_seat_3_skip_coop_ai_seat_during_guide() -> void:
	if "seat_held_by_ai" in _real_net:
		_fake.seat_held_by_ai = _real_net.seat_held_by_ai
		_fake.newcomer_watches = _real_net.newcomer_watches
	_fake.active = true
	_fake.is_host = true
	_fake.my_slot = 1
	_fake.human_slots = [1, 2]
	_fake.peer_to_slot = {1: 1, 42: 2}
	_fake.slot_to_peer = {1: 1, 2: 42}
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_main.solo_ai_slots = {3: true}
	_main.solo_coop_table = true
	_make(1, "Host Squad", 0.0)
	_make(2, "Partner Squad", 2.0)
	_make(3, "AI Trooper", 6.0)
	SoloHarness.start(_main, [3], 1)
	WayIn.set_deploy_fsm(_main, {
		"phase": "main",
		"winner_is_ai": false,
		"human_turn": true,
		"human_out": false,
		"human_scouts": PackedStringArray(),
	})
	WayIn.set_deploy_queue(_main, [])
	WayIn.show_human_deploy_turn(_main, true)

	# (a) New third person joins mid-deployment: gets seat 4 (watcher), NACHTMAHR stays on seat 3,
	# controller stays intact, and clicking "Done — close the phase" works cleanly.
	var new_slot := WayIn.resolve_token_slot(_fake, "new-watcher", 77)
	assert_int(new_slot).override_failure_message(
		"third person joining a co-op room must get seat 4, skipping AI seat 3").is_equal(4)
	_fake.human_slots.append(new_slot)
	WayIn.peer_version_validated(_main, 77)
	assert_bool(_main.solo_ai_slots.has(3)).is_true()
	assert_object(_main.solo_controller).override_failure_message(
		"joining watcher must not drop solo_controller mid-deployment").is_not_null()
	var done_btn := WayIn.deploy_panel_button(_main, "Done")
	assert_object(done_btn).is_not_null()
	if done_btn != null:
		done_btn.pressed.emit()
		await E2EBoot.settle(get_tree(), 4)
	# Host Done closes only host's own seat while partner seat 2 is connected; once partner seat 2
	# also closes, watcher seat 4 does not block finishing the guide and starting the battle.
	var phase_rpcs := func() -> Array:
		return _fake.sent.filter(func(e: Dictionary) -> bool:
			return str(e.get("m", "")) == "_rpc_set_game_phase" and e.get("a", []) == [OPRArmyManager.GamePhase.PLAYING])
	assert_str(str(WayIn.deploy_fsm(_main).get("phase", ""))).override_failure_message(
		"host Done alone must wait for connected partner seat 2 before finishing").is_equal("main")
	assert_array(phase_rpcs.call()).is_empty()
	assert_str(WayIn.close_seat(_main, 2)).is_empty()
	await E2EBoot.settle(get_tree(), 4)
	assert_str(str(WayIn.deploy_fsm(_main).get("phase", ""))).override_failure_message(
		"closing both human seats after third person joined must finish the guide cleanly without waiting on watcher").is_equal("done")
	assert_array(phase_rpcs.call()).override_failure_message(
		"closing both human seats after third person joined must start the battle cleanly without waiting on watcher").has_size(1)

	# (b) Returning guest whose old token held seat 3 before co-op seated NACHTMAHR there:
	# re-homed to a fresh slot (not 3), leaving NACHTMAHR on seat 3.
	_fake.token_to_slot["old-p3"] = 3
	var rejoin_slot := WayIn.resolve_token_slot(_fake, "old-p3", 88)
	assert_int(rejoin_slot).override_failure_message(
		"returning guest whose old seat 3 is held by co-op AI must get a fresh slot").is_greater_equal(5)
	assert_int(_fake.token_to_slot.get("old-p3", 0)).is_equal(rejoin_slot)
	assert_bool(_main.solo_ai_slots.has(3)).is_true()

	# (c) Control: ordinary non-co-op room with AI on seat 2 STILL hands seat 2 to a joining human before the deployment.
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	WayIn.set_deploy_fsm(_main, {})
	_main.solo_coop_table = false
	_main.solo_ai_slots = {2: true}
	_fake.peer_to_slot = {1: 1}
	_fake.slot_to_peer = {1: 1}
	var normal_slot := WayIn.resolve_token_slot(_fake, "normal-p2", 99)
	assert_int(normal_slot).override_failure_message(
		"ordinary non-co-op room must still hand AI seat 2 to a joining human").is_equal(2)


func test_import_dialog_asks_offer_live_and_refuses_seat_3_offline() -> void:
	# Open as host in a two-human room (seat 3 offered), cancel, disconnect.
	_fake.active = true
	_fake.is_host = true
	_fake.human_slots = [1, 2]
	await WayIn.open_import(_main)
	var segs: Node = _main.opr_import_dialog.player_option.get_parent().get_node("PlayerSegments")
	assert_bool((segs.get_child(2) as Button).visible).is_true()
	_main.opr_import_dialog.hide()
	_fake.active = false

	# Open Import directly offline (same path as Opponent -> Two players, one screen -> Bring second army).
	_main.opr_import_dialog.set_player(2)
	_main.opr_import_dialog.show()
	await _runner.simulate_frames(2)
	assert_bool((segs.get_child(2) as Button).visible).override_failure_message(
		"Import dialog opened offline after disconnecting must NOT retain Player 3").is_false()
	_main.opr_import_dialog.hide()

	# Accepting seat 3 offline must be refused with a toast.
	var dummy := OPRApiClient.OPRArmy.new()
	dummy.name = "Offline Seat 3"
	dummy.player_id = 3
	dummy.game_system_abbrev = "gf"
	await WayIn.import_army(_main, dummy, 3, false)
	assert_bool(_main.opr_army_manager.armies.has(3)).override_failure_message(
		"seat 3 import must be refused offline").is_false()
	assert_str(WayIn.last_toast(_main)).contains("Player 3")


func test_phased_deployment_human_turn_broadcasts_shared_log_in_coop() -> void:
	_fake.active = true
	_fake.is_host = true
	_fake.human_slots = [1, 2]
	_main.solo_ai_slots = {3: true}
	_main.solo_coop_table = true
	_make(1, "Host Squad", -48.0)
	_make(2, "Partner Squad", -48.0)
	_make(3, "AI Squad", 48.0)
	SoloHarness.start(_main, [3], 1)
	WayIn.set_deploy_fsm(_main, {
		"phase": "main",
		"phases": [["defender", "half"], ["attacker", "all"]],
		"phase_i": 0,
		"phase_left": 2,
		"human_turn": true,
		"human_out": false,
	})
	_fake.log_broadcasts.clear()
	WayIn.show_human_deploy_turn(_main, true)
	var shared := "\n".join(_fake.log_broadcasts.map(func(e: Dictionary) -> String: return str(e["text"])))
	assert_str(shared).override_failure_message(
		"co-op phased deployment must broadcast the human side's phase turn to partner's battle log").contains(
		"Phase 1 of 2")


func test_only_seat_3_held_for_computer_seat_2_gives_way_to_first_and_returning_guest() -> void:
	if "seat_held_by_ai" in _real_net:
		_fake.seat_held_by_ai = _real_net.seat_held_by_ai
	_fake.active = true
	_fake.is_host = true
	_fake.my_slot = 1
	_fake.human_slots = [1]
	_fake.peer_to_slot = {1: 1}
	_fake.slot_to_peer = {1: 1}
	_main.solo_ai_slots = {2: true}
	WayIn.pin_coop_from_host_setup(_main)   # real hosting path pins solo_coop_table!

	# First guest joins: computer on seat 2 must give way — guest gets seat 2.
	var first_slot := WayIn.resolve_token_slot(_fake, "guest-p2", 42)
	assert_int(first_slot).override_failure_message(
		"first guest joining against AI on seat 2 must get seat 2, not seat 3").is_equal(2)

	# Guest leaves, host hands seat 2 back to the computer, guest returns: must get seat 2 back.
	_fake.peer_to_slot.erase(42)
	_fake.slot_to_peer.erase(2)
	_main.solo_ai_slots = {2: true}
	WayIn.pin_coop_from_host_setup(_main)
	var return_slot := WayIn.resolve_token_slot(_fake, "guest-p2", 43)
	assert_int(return_slot).override_failure_message(
		"returning guest whose token held seat 2 must get seat 2 back from the computer").is_equal(2)


func test_third_human_without_ai_keeps_seat_3_in_import_and_on_rejoin() -> void:
	_fake.active = true
	_fake.is_host = false
	_fake.my_slot = 3
	_fake.my_peer = 77
	_fake.human_slots = [1, 2, 3]
	_main.solo_ai_slots = {}
	_main.solo_coop_table = false

	# Three humans, no computer: player 3 opens Import -> Player 3 (Green) visible & selected,
	# checkbox stays "AI-controlled (Solo)", and import into seat 3 is allowed.
	await WayIn.open_import(_main)
	await _runner.simulate_frames(2)
	var segs: Node = _main.opr_import_dialog.player_option.get_parent().get_node("PlayerSegments")
	assert_bool((segs.get_child(2) as Button).visible).override_failure_message(
		"ordinary 3rd human player must see Player 3 (Green) in Import").is_true()
	assert_int(_main.opr_import_dialog.player_option.get_selected_id()).override_failure_message(
		"ordinary 3rd human player must keep Player 3 selected in Import").is_equal(3)
	assert_str(_main.opr_import_dialog.ai_check.text).is_equal("AI-controlled (Solo)")
	assert_bool(WayIn.army_import_allowed(_main, 3)).is_true()
	_main.opr_import_dialog.hide()

	# After leaving and rejoining on seat 3, opening Import still shows and selects Player 3.
	await WayIn.open_import(_main)
	await _runner.simulate_frames(2)
	assert_bool((segs.get_child(2) as Button).visible).is_true()
	assert_int(_main.opr_import_dialog.player_option.get_selected_id()).is_equal(3)
	assert_str(_main.opr_import_dialog.ai_check.text).is_equal("AI-controlled (Solo)")
	_main.opr_import_dialog.hide()


func test_coop_watcher_excluded_from_ready_and_refused_import_and_remote_header() -> void:
	if "seat_held_by_ai" in _real_net:
		_fake.seat_held_by_ai = _real_net.seat_held_by_ai
	if "seat_is_watcher" in _real_net:
		_fake.seat_is_watcher = _real_net.seat_is_watcher
	_fake.active = true
	_fake.is_host = true
	_fake.my_slot = 1
	_fake.human_slots = [1, 2]
	_fake.connected_peers = [42]
	_fake.validated_peers = {42: true}
	_fake.peer_to_slot = {1: 1, 42: 2}
	_fake.slot_to_peer = {1: 1, 2: 42}
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_main.solo_ai_slots = {3: true}
	_main.solo_coop_table = true
	_make(1, "Host Squad", 0.0)
	_make(2, "Partner Squad", 2.0)
	_make(3, "AI Trooper", 6.0)
	SoloHarness.start(_main, [3], 1)

	# Third person joins during deployment -> gets watcher seat 4.
	var watcher_slot := WayIn.resolve_token_slot(_fake, "watcher-tok", 77)
	assert_int(watcher_slot).is_equal(4)
	_fake.connected_peers.append(77)
	_fake.validated_peers[77] = true
	_fake.human_slots.append(watcher_slot)

	# seated_slots() must exclude watcher seat 4 so Ready only counts seats 1 and 2!
	assert_array(_fake.seated_slots()).override_failure_message(
		"co-op watcher above seat 3 must be excluded from seated_slots()").is_equal([1, 2])
	var ready_slots := {1: true, 2: true}
	var all_ready := true
	for s in _fake.seated_slots():
		if not ready_slots.get(int(s), false):
			all_ready = false
	assert_bool(all_ready).override_failure_message(
		"host + partner Ready must start battle without watcher seat 4").is_true()

	# Host refuses a remote army header arriving from watcher seat 4 with the exact toast.
	WayIn.remote_army_header(_main, 4, "Watcher Army", 1)
	assert_bool(WayIn.has_incoming_army(_main, 4)).override_failure_message(
		"host must refuse remote army header from a co-op watcher seat").is_false()
	assert_str(FLOW.toast(_main)).is_equal(
		"This game against NACHTMAHR has no free seat. You are watching.")

	# Watcher clicks "Import OPR Army": gets the same toast and NO import window opens.
	_fake.is_host = false
	_fake.my_slot = 4
	_fake.my_peer = 77
	_main.opr_import_dialog.hide()
	await WayIn.open_import(_main)
	assert_bool(_main.opr_import_dialog.visible).override_failure_message(
		"Import window must not open for a co-op watcher").is_false()
	assert_str(WayIn.last_toast(_main)).is_equal(
		"This game against NACHTMAHR has no free seat. You are watching.")


func test_watcher_cannot_toggle_ai_seat_ui_or_raw_command() -> void:
	WayIn.wire_army_and_command_signals(_main, _fake)
	if "seat_held_by_ai" in _real_net:
		_fake.seat_held_by_ai = _real_net.seat_held_by_ai
	if "seat_is_watcher" in _real_net:
		_fake.seat_is_watcher = _real_net.seat_is_watcher
	_fake.active = true
	_fake.is_host = true
	_fake.my_slot = 1
	_fake.human_slots = [1, 2, 4]
	_fake.connected_peers = [42, 77]
	_fake.validated_peers = {42: true, 77: true}
	_fake.peer_to_slot = {1: 1, 42: 2, 77: 4}
	_fake.slot_to_peer = {1: 1, 2: 42, 4: 77}
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_main.solo_ai_slots = {3: true}
	_main.solo_coop_table = true
	_make(1, "Host Squad", 0.0)
	_make(2, "Partner Squad", 2.0)
	_make(3, "AI Trooper", 6.0)
	_main.opr_army_manager.armies = {1: null, 2: null, 3: null}
	WayIn.host_record_ready(_fake, 1, true)
	_fake.sent.clear()

	# Raw wire ask_ai_seat from watcher seat 4 (peer 77) must be refused and leave co-op + votes intact.
	WayIn.deliver_raw_command(_fake, 77, "ask_ai_seat", {"slot": 3, "on": false})
	assert_bool(_main.solo_ai_slots.has(3)).override_failure_message(
		"watcher raw ask_ai_seat must not untick AI plays P3").is_true()
	assert_bool(_main.is_coop_table()).override_failure_message(
		"watcher raw ask_ai_seat must not drop co-op").is_true()
	assert_bool(WayIn.ready_for_slot(_fake, 1)).override_failure_message(
		"refused watcher ask_ai_seat must keep existing Ready votes intact").is_true()
	var refused := _fake.sent.filter(func(e: Dictionary) -> bool:
		return e.get("t") == "ask_ai_seat" and int(e.get("to", 0)) == 77)
	assert_int(refused.size()).override_failure_message(
		"host must answer watcher ask_ai_seat with a refusal command").is_equal(1)
	assert_str(str((refused[0]["p"] as Dictionary).get("refused", ""))).is_equal(
		"This game against NACHTMAHR has no free seat. You are watching.")

	# On the watcher's own table, the AI plays P3 box is locked with the watching tooltip.
	_fake.is_host = false
	_fake.my_slot = 4
	_fake.my_peer = 77
	WayIn.refresh_solo_panel(_main)
	await _runner.simulate_frames(2)
	var cb := WayIn.find_ai_plays_checkbox(_main, 3)
	assert_object(cb).is_not_null()
	assert_bool(cb.disabled).override_failure_message(
		"co-op watcher must have AI plays P3 checkbox disabled").is_true()
	assert_str(cb.tooltip_text).is_equal(
		"This game against NACHTMAHR has no free seat. You are watching.")


func test_host_busy_guard_and_refused_watcher_header_unblocks_later_ready() -> void:
	WayIn.wire_army_and_command_signals(_main, _fake)
	if "seat_held_by_ai" in _real_net:
		_fake.seat_held_by_ai = _real_net.seat_held_by_ai
	if "seat_is_watcher" in _real_net:
		_fake.seat_is_watcher = _real_net.seat_is_watcher
	_fake.active = true
	_fake.is_host = true
	_fake.my_slot = 1
	_fake.human_slots = [1, 2, 4]
	_fake.connected_peers = [42, 77]
	_fake.validated_peers = {42: true, 77: true}
	_fake.peer_to_slot = {1: 1, 42: 2, 77: 4}
	_fake.slot_to_peer = {1: 1, 2: 42, 4: 77}
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_main.solo_ai_slots = {}
	_main.solo_coop_table = false

	# Seat 4 is loading an army: host ticking AI plays P3 must be refused with the loading sentence.
	_fake.busy_remote_peers = {77: true}
	WayIn.toggle_ai_seat(_main, true, 3)
	assert_bool(_main.solo_ai_slots.has(3)).override_failure_message(
		"host must not toggle AI plays P3 while a remote peer is loading an army").is_false()
	assert_str(WayIn.last_toast(_main)).is_equal(
		"An army is currently loading — try again once it finishes")

	# Race: seat 4 finished local busy, host ticks P3, then seat 4's header arrives over the wire.
	_fake.busy_remote_peers.clear()
	WayIn.toggle_ai_seat(_main, true, 3)
	assert_bool(_main.is_coop_table()).is_true()
	WayIn.deliver_raw_command(_fake, 77, "rpc", {"m": "sync_army_header", "a": [4, "Late Army", 1, 7]})
	assert_bool(WayIn.has_incoming_army(_main, 4)).is_false()
	assert_bool(_fake.armies_on_their_way.has(4)).override_failure_message(
		"refused watcher army header must clear armies_on_their_way so later Ready is not queued forever").is_false()

	# Host later unticks P3 -> seat 4 is a player again and its Ready counts at once.
	WayIn.toggle_ai_seat(_main, false, 3)
	assert_bool(_main.is_coop_table()).is_false()
	WayIn.deliver_raw_command(_fake, 77, "rpc", {"m": "_rpc_report_ready", "a": [true, 0, 0]})
	assert_bool(WayIn.ready_for_slot(_fake, 4)).override_failure_message(
		"after co-op ends, seat 4's Ready must count instead of staying queued behind a refused header").is_true()


func test_third_human_clicking_player_1_in_import_keeps_player_3_visible() -> void:
	_fake.active = true
	_fake.is_host = false
	_fake.my_slot = 3
	_fake.my_peer = 77
	_fake.human_slots = [1, 2, 3]
	_main.solo_ai_slots = {}
	_main.solo_coop_table = false

	await WayIn.open_import(_main)
	await _runner.simulate_frames(2)
	var segs: Node = _main.opr_import_dialog.player_option.get_parent().get_node("PlayerSegments")
	assert_bool((segs.get_child(2) as Button).visible).is_true()
	# Clicking Player 1 must keep the player's own assigned Player 3 segment visible.
	(segs.get_child(0) as Button).pressed.emit()
	assert_bool((segs.get_child(2) as Button).visible).override_failure_message(
		"clicking Player 1 must not hide an ordinary 3rd player's own Player 3 segment").is_true()
	(segs.get_child(2) as Button).pressed.emit()
	assert_int(_main.opr_import_dialog.player_option.get_selected_id()).is_equal(3)
	assert_str(_main.opr_import_dialog.ai_check.text).is_equal("AI-controlled (Solo)")
	_main.opr_import_dialog.hide()


func test_importer_stays_busy_until_broadcast_finishes_blocking_host_tick() -> void:
	_fake.active = true
	_fake.is_host = false
	_fake.my_slot = 4
	_fake.my_peer = 77
	_fake.human_slots = [1, 2, 4]
	_fake.connected_peers = [42, 77]
	_fake.validated_peers = {42: true, 77: true}
	_fake.peer_to_slot = {1: 1, 42: 2, 77: 4}
	_fake.slot_to_peer = {1: 1, 2: 42, 4: 77}
	_fake.hold_army_broadcast = true
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_main.solo_ai_slots = {}
	_main.solo_coop_table = false

	var army := OPRApiClient.OPRArmy.new()
	army.name = "Long List"
	army.player_id = 4
	army.game_system_abbrev = "gf"
	var u := OPRApiClient.OPRUnit.new()
	u.name = "Infantry"
	u.size = 1
	u.quality = 4
	u.defense = 4
	army.units = [u]

	var import_done := [false]
	(func() -> void:
		await WayIn.import_army(_main, army, 4, false)
		import_done[0] = true).call()

	for _i in 120:
		if _fake.broadcast_started:
			break
		await _runner.simulate_frames(1)
	assert_bool(_fake.broadcast_started).override_failure_message(
		"sender must reach _broadcast_army_import").is_true()

	# Mid-transfer: header went out ahead of peer_busy(false), and _is_army_syncing keeps the host gate closed.
	assert_bool(_fake.header_before_unbusy).override_failure_message(
		"army header must be sent ahead of peer_busy(false)").is_true()
	assert_bool(WayIn.army_syncing(_main)).is_true()
	_fake.is_host = true
	_fake.my_slot = 1
	WayIn.toggle_ai_seat(_main, true, 3)
	assert_bool(_main.solo_ai_slots.has(3)).override_failure_message(
		"host tick on P3 must be refused while sender's army transfer is still in flight").is_false()
	assert_str(WayIn.last_toast(_main)).is_equal(
		"An army is currently loading — try again once it finishes")

	# Finish the transfer: syncing clears and host's tick succeeds afterwards.
	_fake.resume_army_broadcast.emit()
	for _i in 60:
		if not WayIn.army_syncing(_main):
			break
		await _runner.simulate_frames(1)
	assert_bool(import_done[0]).is_true()
	assert_bool(_fake.busy_history.back()).override_failure_message(
		"importer must clear peer busy flag after starting the transfer").is_false()
	assert_bool(_fake.is_any_remote_peer_busy()).is_false()
	WayIn.toggle_ai_seat(_main, true, 3)
	assert_bool(_main.solo_ai_slots.has(3)).override_failure_message(
		"host tick on P3 must succeed once the sender's army transfer has finished").is_true()


## Two imports of one seat back to back: the transfer of the first one ends while the second one still loads. The seat stays
## busy until the second one is on its way.
func test_the_end_of_an_older_transfer_does_not_end_the_busy_of_the_next_import() -> void:
	_main.add_child(_fake)   # the wait for the host's answer needs the tree's clock
	_fake.active = true
	_fake.is_host = false
	_fake.my_slot = 4
	_fake.my_peer = 77
	_fake.human_slots = [1, 2, 4]
	_fake.hold_army_broadcast = true
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_main.solo_ai_slots = {}
	_main.solo_coop_table = false
	await WayIn.import_army(_main, _one_unit_list("First"), 4, false)
	assert_bool(WayIn.army_syncing(_main)).override_failure_message("fixture: the first list is not under way").is_true()
	assert_bool(_fake.busy_history.back()).is_false()

	var second_done := [false]
	(func() -> void:
		await WayIn.import_army(_main, _one_unit_list("Second"), 4, false)
		second_done[0] = true).call()
	await _runner.simulate_frames(3)
	assert_bool(_fake.awaiting_army_withdrawal()).override_failure_message("fixture: the second list does not wait").is_true()
	assert_bool(_fake.busy_history.back()).is_true()
	_fake.hold_army_broadcast = false
	_fake.resume_army_broadcast.emit()
	await _runner.simulate_frames(3)
	assert_bool(WayIn.army_syncing(_main)).is_false()
	assert_bool(_fake.busy_history.back()).override_failure_message(
		"the first transfer ended the busy of the second import").is_true()

	var asked: Array = _fake.sent.filter(func(f: Dictionary) -> bool: return str(f.get("m", "")) == "_rpc_report_ready")
	WayIn.deliver_raw_command(_fake, 1, "rpc", {"m": "_rpc_ready_withdrawn", "a": [asked.back()["a"][1]]})
	for _i in 120:
		if second_done[0]:
			break
		await _runner.simulate_frames(1)
	assert_bool(second_done[0]).is_true()
	assert_str(_main.opr_army_manager.armies[4].name).is_equal("Second")
	assert_bool(_fake.busy_history.back()).override_failure_message("the last import did not end the busy").is_false()


func _one_unit_list(title: String) -> OPRApiClient.OPRArmy:
	var army := OPRApiClient.OPRArmy.new()
	army.name = title
	army.player_id = 4
	army.game_system_abbrev = "gf"
	var unit := OPRApiClient.OPRUnit.new()
	unit.name = "Infantry"
	unit.size = 1
	unit.quality = 4
	unit.defense = 4
	army.units = [unit]
	return army
