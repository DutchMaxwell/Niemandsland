extends GdUnitTestSuite
## AoF: Regiments Advanced Rules 3.6.1, Ambush: "may be deployed within 1" of any table edge, over 9" away from enemy
## units". From PENDING_EPOCH_AOFR_AMBUSH_EDGE (204) the AI lands in the 1" band and says so; at 203 it lands near the
## objective. The human warning names the edge band through NmlCore.arrival_edge_breach, including Infiltrate's 6" band
## from its own epoch (220). Real: the main scene, SoloController's arrival search, the rules core and its doors.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ArrivalFacade := preload("res://test/support/arrival_facade.gd")
const INCH := 0.0254
const AMBUSH_EPOCH := 204
const INFILTRATE_EPOCH := 220

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_epoch_before = AiActRecorder.rules_epoch
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.start(_main)
	SoloHarness.instant(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


func _carrier(pid: int, unit_name: String, rules: Array, at: Vector3 = Vector3.ZERO) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [at])
	u.unit_properties["game_system"] = "aofr"
	u.unit_properties["faction_folder"] = "dwarves"
	u.unit_properties["special_rules"] = rules
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _zone() -> Rect2:
	return Rect2(Vector2(-0.61, -0.61), Vector2(1.22, 1.22))


## Metres from the unit's closest base to its nearest edge of `table` (ADV p.5); -1.0 when a model hangs off it.
func _unit_edge_gap_m(unit: GameUnit, table: Rect2) -> float:
	var gap := INF
	for m in unit.get_alive_models():
		var mi := m as ModelInstance
		var p := mi.node.global_position
		var r := SoloController.model_base_radius_m(mi)
		var near := minf(minf(p.x - table.position.x, table.end.x - p.x), minf(p.z - table.position.y, table.end.y - p.z)) - r
		if near < -1e-6:
			return -1.0
		gap = minf(gap, near)
	return gap


func test_a_regiments_ambusher_lands_in_the_one_inch_edge_band_and_says_so() -> void:
	for epoch in [AMBUSH_EPOCH - 1, AMBUSH_EPOCH]:
		AiActRecorder.rules_epoch = epoch
		var solo = _main.solo_controller
		var enemy := _carrier(1, "Watchers %d" % epoch, ["Fearless"])
		enemy.unit_properties["game_system"] = "gf"
		var ambusher := _carrier(2, "Stalkers %d" % epoch, ["Ambush"])
		ambusher.unit_properties["ambush_reserve"] = true
		solo.ambush_reserve = [ambusher]
		solo._deploy_objectives = [Vector2.ZERO]
		var entries: Array = []
		for m in enemy.get_alive_models():
			var mi := m as ModelInstance
			entries.append({"pos": Vector2(mi.node.global_position.x, mi.node.global_position.z), "min_dist_m": 0.0,
				"pad_m": SoloController.model_base_radius_m(mi)})
		assert_object(solo.arrive_one_ambush_unit(_zone(), entries, [], 2, [])).is_equal(ambusher)
		var gap := _unit_edge_gap_m(ambusher, _zone())
		var in_band := gap >= 0.0 and gap <= 1.0 * INCH + 1e-6
		var text := ArrivalFacade.ambush_arrival_text(_main, ambusher)
		if epoch == AMBUSH_EPOCH:
			assert_bool(in_band).override_failure_message("at 204 the ambusher must land within 1\" of an edge").is_true()
			assert_str(text).contains("AI Ambush: Stalkers 204 arrives — within 1\" of a table edge, >9\" from your units")
		else:
			assert_bool(in_band).override_failure_message("at 203 the old arrival lands on the objective").is_false()
			assert_str(text).contains("near an objective, >9\" from your units")


func test_a_regiments_ambush_human_arrival_mid_table_warns_the_edge_band_from_the_epoch() -> void:
	for epoch in [AMBUSH_EPOCH - 1, AMBUSH_EPOCH]:
		AiActRecorder.rules_epoch = epoch
		var ambusher := _carrier(1, "Lurkers %d" % epoch, ["Ambush"])
		ArrivalFacade.warn_ambush_proximity(_main, ambusher)
		var text := _log_text()
		if epoch == AMBUSH_EPOCH:
			assert_str(text).contains("Lurkers 204's closest base")
			assert_str(text).contains("Ambush arrivals must land within 1\" of a table edge")
		else:
			assert_str(text).not_contains("Lurkers 203's closest base")


func test_the_edge_warning_measures_a_rectangular_base_by_its_edge() -> void:
	AiActRecorder.rules_epoch = AMBUSH_EPOCH
	var table := ArrivalFacade.table_rect(_main)
	var half_short := 12.5 * 0.001
	var flush := _carrier(1, "Flush 204", ["Ambush"], Vector3(0.0, 0.0, table.position.y + half_short))
	flush.unit_properties["base_is_oval"] = true
	flush.unit_properties["base_width_mm"] = 50
	flush.unit_properties["base_depth_mm"] = 25
	ArrivalFacade.warn_ambush_proximity(_main, flush)
	assert_str(_log_text()).not_contains("Flush 204's closest base")
	var away := _carrier(1, "Away 204", ["Ambush"], Vector3(0.0, 0.0, table.position.y + half_short + 1.5 * INCH))
	away.unit_properties["base_is_oval"] = true
	away.unit_properties["base_width_mm"] = 50
	away.unit_properties["base_depth_mm"] = 25
	ArrivalFacade.warn_ambush_proximity(_main, away)
	var text := _log_text()
	assert_str(text).contains("Away 204's closest base")
	assert_str(text).contains("stands 1.5\" from the nearest table edge")
	assert_str(text).contains("Ambush arrivals must land within 1\" of a table edge")


func test_an_infiltrator_human_arrival_names_its_six_inch_edge_band_from_its_epoch() -> void:
	AiActRecorder.rules_epoch = INFILTRATE_EPOCH
	var infiltrator := _carrier(1, "Rangers 220", ["Infiltrate"])
	ArrivalFacade.warn_ambush_proximity(_main, infiltrator)
	var text := _log_text()
	assert_str(text).contains("Rangers 220's closest base")
	assert_str(text).contains("Infiltrate arrivals must land within 6\" of a table edge")


func test_nearest_file_controls_both_edge_bands_after_a_turn() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	for band in [1.0, 6.0]:
		for yaw in [0.0, PI / 2]:
			var depth := 0.0125 if yaw == 0.0 else 0.025
			var z: float = (24.0 - band) * INCH - depth
			var near := [0.0, z, Vector2(0.025, 0.0125).length(), false, 0.025, 0.0125, yaw, true]
			var far := near.duplicate()
			far[1] -= 2.0 * depth
			var ask := {"epoch": AMBUSH_EPOCH if band == 1.0 else INFILTRATE_EPOCH,
				"board_w_in": 72.0, "board_d_in": 48.0, "band_in": band, "bases": [far, near]}
			var flush: Dictionary = core.arrival_edge_breach(JSON.stringify(ask, "", false, true))
			assert_that(flush).is_equal({})
			near[1] -= 0.05 * INCH
			ask.bases.reverse()
			var miss: Dictionary = core.arrival_edge_breach(JSON.stringify(ask, "", false, true))
			assert_float(miss.get("gap_in", -1.0)).is_equal_approx(band + 0.05, 0.00001)
			assert_float(miss.get("band_in", -1.0)).is_equal(band)
