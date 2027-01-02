extends GdUnitTestSuite
## E2E — epoch 270 mission marker spots: one marker-laying moment at begin side, one owner model
## (the player who placed the marker, never the zone number), Ambush's defender line, the table
## markers a cold load continues from, and the owners a co-op room state carries.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/mission_marker_spots_270_facade.gd")
const CoopFacade := preload("res://test/support/coop_online_r2_facade.gd")
const SAVE_PATH := "user://e2e_mission_marker_spots_270_test.nml"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int
var _system_before: String
var _tables: Array = []
var _f: RefCounted


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_epoch_before = AiActRecorder.rules_epoch
	_system_before = _main.opr_army_manager.table_system
	AiActRecorder.rules_epoch = AiActRecorder.PENDING_EPOCH_MARKER_SPOTS
	Facade.reset_statics()
	_main.terrain_overlay.set_deployment_colors_flipped(false)
	_main.opr_army_manager.table_system = "gf"
	SoloHarness.table_size(_main, Vector2(6, 4))
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	SoloHarness.start(_main, [2], 1)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.no_autosave(_main)
	_main.battle_log.clear()
	_f = Facade.new(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	for t in _tables:
		if is_instance_valid(t["main"]):
			var m: Node = t["main"]
			CoreActivation.reset_all(m)
			m.network_manager = t["real_net"]
			m.radial_menu_controller.network_manager = t["real_net"]
			m.object_manager._network_manager = t["real_net"]
			if m.solo_controller != null:
				m.solo_controller.network_manager = t["real_net"]
	for t in _tables:
		if is_instance_valid(t["net"]):
			t["net"].free()
	_tables.clear()
	if is_instance_valid(_main):
		_main.opr_army_manager.table_system = _system_before
	Facade.reset_statics()
	ProjectSettings.set_setting("niemandsland/pending_load_path", "")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_f = null


func test_a_sabotage_lays_its_markers_at_begin_side_with_the_placing_owner(timeout := 120000) -> void:
	_f.arm_mission("sabotage")
	_f.apply_mission(4)
	assert_int(_f.positions_world().size()).is_equal(0)
	_f.set_side_fsm(4)
	await _f.pick_side(false)
	var spots: Array = _f.positions_in()
	assert_int(spots.size()).is_equal(2)
	assert_float((spots[0] as Vector2).y).is_equal_approx(12.0, 0.001)
	assert_float((spots[1] as Vector2).y).is_equal_approx(-12.0, 0.001)
	assert_array(_f.owned_by()).is_equal([2, 1])
	var world: Array = _f.positions_world()
	_f.place_unit(2, "Raider", [world[0]])
	_f.book_round_end()
	assert_bool(_f.destroyed(0)).is_false()
	_f.clear_units()


func test_b_demolition_refuses_one_side_and_scores_the_placed_marker(timeout := 120000) -> void:
	var cells: Array = []
	for cx in range(6, 24):
		for cz in [10, 11]:
			cells.append([cx, cz])
	_f.block_cells(cells)
	_f.arm_mission("demolition")
	_f.apply_mission(4)
	assert_int(_f.positions_world().size()).is_equal(0)
	_f.set_side_fsm(4)
	await _f.pick_side(false)
	var spots: Array = _f.positions_in()
	assert_int(spots.size()).is_equal(1)
	assert_float((spots[0] as Vector2).y).is_greater(0.0)
	assert_array(_f.owned_by()).is_equal([2])
	var log: String = _f.log_text()
	assert_str(log).contains("player 1 cannot place the marker")
	assert_str(log).contains("player 2 places the front-line marker")
	_f.book_round_end()
	assert_array(SoloController.mission_vp).is_equal([0, 1])


func test_c_king_of_the_hill_short_edge_uses_the_short_edge_zones(timeout := 120000) -> void:
	SoloHarness.table_size(_main, Vector2(4, 4))
	_main.opr_army_manager.table_system = "aofs"
	_f.block_cells([[11, 11], [11, 12], [12, 11], [12, 12]])
	_f.arm_mission("king_of_the_hill")
	_f.apply_mission(3)
	assert_int(_f.positions_world().size()).is_equal(0)
	_f.set_side_fsm(3)
	await _f.pick_edge("neg_x")
	var spots: Array = _f.positions_in()
	assert_int(spots.size()).is_equal(1)
	var p: Vector2 = spots[0]
	assert_float(absf(p.x)).is_less(3.0)
	assert_float(absf(p.y)).is_greater_equal(4.0)


func test_d_sabotage_short_edge_lays_nothing_when_both_front_lines_are_blocked(timeout := 120000) -> void:
	_main.opr_army_manager.table_system = "aofs"
	var cells: Array = []
	for cx in [6, 7, 22, 23]:
		for cz in range(0, 30):
			cells.append([cx, cz])
	_f.block_cells(cells)
	_f.arm_mission("sabotage")
	_f.apply_mission(4)
	assert_int(_f.positions_world().size()).is_equal(0)
	_f.set_side_fsm(4)
	await _f.pick_edge("neg_x")
	assert_int(_f.positions_world().size()).is_equal(0)
	assert_array(_f.owned_by()).is_equal([])
	var log: String = _f.log_text()
	assert_str(log).contains("player 1 cannot place the marker")
	assert_str(log).contains("player 2 cannot place the marker")
	assert_str(log).not_contains("places the front-line marker")


func test_e_a_cold_load_continues_at_attack_and_defend_and_lays_ambush_at_begin_side(timeout := 120000) -> void:
	_f.arm_mission("ambush")
	_f.apply_mission(1)
	_f.set_side_fsm(1, false, [6, 2])
	assert_int(_f.save_game(SAVE_PATH)).is_equal(OK)
	_runner = null
	var res := await Facade.cold_start_and_continue(get_tree(), _root_before, SAVE_PATH)
	_main = res["main"]
	assert_int(int(res["loaded"])).is_equal(1)
	_f = Facade.new(_main)
	assert_int(_f.positions_world().size()).is_equal(0)
	await _f.choose_role("attacker", 6, 2)
	assert_int(_f.positions_world().size()).is_equal(0)
	await _f.pick_side(false)
	assert_int(_f.positions_world().size()).is_equal(1)
	assert_array(_f.owned_by()).is_equal([])
	var log: String = _f.log_text()
	assert_str(log).contains("player 2 (defender) places first")
	assert_str(log).contains("player 2 rolls cell")


func test_f_ambush_keeps_a_hand_placed_marker_and_asks_roles_without_laying(timeout := 120000) -> void:
	_f.arm_mission("ambush")
	_f.apply_mission(1)
	_f.set_side_fsm(1, false, [6, 2])
	_f.place_hand_marker(5, 5)
	await _f.choose_role("attacker", 6, 2)
	await _f.pick_side(false)
	var spots: Array = _f.positions_in()
	assert_int(spots.size()).is_equal(1)
	assert_float((spots[0] as Vector2).distance_to(Vector2(5, 5))).is_less(0.01)
	assert_array(_f.owned_by()).is_equal([])


func test_g_breakthrough_lays_four_markers_at_begin_side(timeout := 120000) -> void:
	for seed_val in [1, 7, 42]:
		_f.clear_objectives()
		_main.battle_log.clear()
		Facade.reset_statics()
		_f.arm_mission("breakthrough")
		_f.apply_mission(seed_val)
		assert_int(_f.positions_world().size()).is_equal(0)
		_f.set_side_fsm(seed_val)
		await _f.pick_side(false)
		assert_int(_f.positions_world().size()).is_equal(4)
		assert_array(_f.owned_by()).is_equal([])
		assert_int(_f.log_text().count("places marker")).is_equal(4)
		assert_str(SoloController.winner_side(null, [1, 1, 1, 1], 1, 1)).is_equal("p1")


func test_h_coop_host_lays_markers_once_and_the_room_state_carries_the_owners(timeout := 120000) -> void:
	_main.solo_coop_table = true
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	for pid in [1, 2, 3]:
		var a := OPRApiClient.OPRArmy.new()
		a.name = "Army %d" % pid
		_main.opr_army_manager.armies[pid] = a
	SoloHarness.start(_main, [3], 1)
	var hreal: Node = _main.network_manager
	var grun: GdUnitSceneRunner = scene_runner(E2EBoot.MAIN_SCENE)
	var gmain: Node = grun.scene()
	await grun.simulate_frames(4)
	SoloHarness.table_size(gmain, Vector2(6, 4))
	var greal: Node = gmain.network_manager
	var hnet: Facade.WiredNet = auto_free(Facade.WiredNet.new())
	var gnet: Facade.WiredNet = auto_free(Facade.WiredNet.new())
	hnet.is_host = true
	hnet.my_slot = 1
	hnet.my_peer = 1
	hnet.owner_main = _main
	hnet.connected_peers = [42]
	hnet.validated_peers = {42: true}
	hnet.peer_to_slot = {1: 1, 42: 2}
	hnet.slot_to_peer = {1: 1, 2: 42}
	hnet.army_manager = _main.opr_army_manager
	gnet.is_host = false
	gnet.my_slot = 2
	gnet.my_peer = 42
	gnet.owner_main = gmain
	gnet.peer_to_slot = {1: 1, 42: 2}
	gnet.slot_to_peer = {1: 1, 2: 42}
	gnet.army_manager = gmain.opr_army_manager
	hnet.peers_by_id = {1: hnet, 42: gnet}
	gnet.peers_by_id = {1: hnet, 42: gnet}
	CoopFacade.wire_net_signals(_main, hnet)
	CoopFacade.wire_net_signals(gmain, gnet)
	_main.network_manager = hnet
	_main.radial_menu_controller.network_manager = hnet
	_main.object_manager._network_manager = hnet
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_main.solo_controller.network_manager = hnet
	CoopFacade.set_fast_batch(_main)
	SoloHarness.no_autosave(_main)
	gmain.solo_coop_table = true
	gmain.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	for pid in [1, 2, 3]:
		var a := OPRApiClient.OPRArmy.new()
		a.name = "Army %d" % pid
		gmain.opr_army_manager.armies[pid] = a
	SoloHarness.start(gmain, [3], 1)
	gmain.network_manager = gnet
	gmain.radial_menu_controller.network_manager = gnet
	gmain.object_manager._network_manager = gnet
	gmain.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	gmain.solo_controller.network_manager = gnet
	CoopFacade.set_fast_batch(gmain)
	SoloHarness.no_autosave(gmain)
	_tables.append({"main": _main, "net": hnet, "real_net": hreal, "runner": _runner})
	_tables.append({"main": gmain, "net": gnet, "real_net": greal, "runner": grun})
	_f.arm_mission("sabotage")
	_f.apply_mission(4)
	_f.set_side_fsm(4)
	assert_int(_f.positions_world().size()).is_equal(0)
	await _f.pick_side(false)
	await E2EBoot.settle(get_tree(), 6)
	assert_array(_f.owned_by()).is_equal([2, 1])
	var guest_spots: Array = []
	for pos in gmain.terrain_overlay.get_objectives():
		guest_spots.append(Vector2((pos as Vector3).x, (pos as Vector3).z) / SoloController.INCHES_TO_METERS)
	assert_array(guest_spots).is_equal(_f.positions_in())
	var payload: Dictionary = {}
	for e in hnet.sent:
		if str((e as Dictionary).get("t", "")) == "coop_room_state":
			payload = (e as Dictionary).get("p", {}) as Dictionary
	assert_dict(payload).is_not_empty()
	var payload_rows: Array = []
	for marker in (payload["mission"] as Dictionary)["markers"]:
		payload_rows.append(int((marker as Dictionary).get("owned_by", 0)))
	assert_array(payload_rows).is_equal([2, 1])
	Facade.reset_statics()
	gmain.terrain_overlay.update_objectives([])
	Facade.apply_room_state(gmain, payload)
	assert_int(gmain.terrain_overlay.get_objectives().size()).is_equal(2)
	var guest_rows: Array = []
	for marker in SoloController.mission_markers:
		guest_rows.append(int((marker as Dictionary).get("owned_by", 0)))
	assert_array(guest_rows).is_equal([2, 1])
