extends GdUnitTestSuite
## Compare the same physical board across previews, the live activation and the legal move queries.
const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _root_before: Array
var _main: Node
var _sc: SoloController
var _epoch: int
var _foe: GameUnit


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)
	_sc = _main.solo_controller
	_foe = Boot.make_unit(_main, 1, "Target", [Vector3(0, 0, 13 * INCH)])
	_sc.army_manager.game_units[_foe.unit_id] = _foe


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(points: Array, rules: Array, faction := "dark_elves") -> GameUnit:
	var u := Boot.make_unit(_main, 2, "Movers", points)
	u.unit_properties.merge({"game_system": "aof", "faction_folder": faction, "special_rules": rules})
	_sc.army_manager.game_units[u.unit_id] = u
	return u


func test_rings_show_untargeted_bands_but_the_charge_gate_reads_the_foe() -> void:
	var u := _unit([Vector3.ZERO], ["Musician", "Rapid Rush"])
	_foe.unit_properties.merge({"game_system": "aof", "faction_folder": "dark_elves", "special_rules": ["Melee Shrouding"]})
	var core: Object = _sc._core_node_ready()
	var h := CoreActivation.move_board(_sc)
	var neutral: Dictionary = core.move_allowance(h, u.unit_id)
	var b := CoreActivation.activation_bands(_sc, h, u, _foe, 0.0, {})
	var gap := _sc.charge_from_in(u, _foe, 13.0)
	var gate := CoreActivation.charge_gate(_sc, u, _foe, b["charge_band"], gap, h)
	core.release(h)
	var mrc: MovementRangeController = _main.movement_range_controller
	var node: Node3D = u.models[0].node
	var ui := mrc.ui_bands_for_model(node)
	mrc.toggle([node])
	for tag: String in ["Advance", "Rush", "Charge"]:
		var key := tag.to_lower()
		assert_float(float(ui[key])).is_equal(float(neutral[key]))
		var label := mrc.get_node("MovementRange/%sLabel" % tag) as Label3D
		var radius := SoloController.model_base_radius_m(u.models[0]) + float(neutral[key]) * INCH
		assert_float(label.position.z).is_equal_approx(radius, 0.00001)
		assert_str(label.text).is_equal('%s %d"' % [tag, neutral[key]])
	mrc.clear(node)
	assert_array([b.advance, b.rush, b.reach, b.charge_band]).is_equal([7.0, 19.0, 13.0, 11.0])
	assert_float(gap).is_equal(CoreActivation.melee_gap_in(u, _foe))
	assert_float(gap).is_between(11.01, 12.99)
	assert_str(gate.clause).is_equal("band")
	assert_str(_sc.charge_illegal_why(u, _foe, b.reach)).contains("out of charge band")
	AiActRecorder.rules_epoch = 72
	assert_float(_sc.charge_from_in(u, _foe, 13.0)).is_equal(13.0)


func test_grounded_speed_first_model_and_a_tied_board() -> void:
	var u := _unit([Vector3.ZERO, Vector3(12 * INCH, 0, 0)], ["Grounded Speed"], "volcanic_dwarves")
	var terrain = _main.terrain_overlay
	terrain.grid_cells = {terrain.world_to_cell(Vector3.ZERO): terrain.TerrainType.FOREST}
	var mrc: MovementRangeController = _main.movement_range_controller
	AiActRecorder.rules_epoch = 76
	var h := CoreActivation.move_board(_sc)
	var b := CoreActivation.activation_bands(_sc, h, u, _foe, 0.0, {})
	_sc._core_node_ready().release(h)
	assert_float(float(b.advance)).is_equal(6.0)
	AiActRecorder.rules_epoch = 75
	assert_int(SoloController.move_bands_for_unit(u, mrc).advance).is_equal(8)
	AiActRecorder.rules_epoch = 76
	assert_int(SoloController.move_bands_for_unit(u, mrc).advance).is_equal(int(b.advance))
	# A model preview still samples the selected base alone.
	assert_int(mrc.ui_bands_for_model(u.models[0].node).advance).is_equal(8)
	assert_int(mrc.ui_bands_for_model(u.models[1].node).advance).is_equal(6)


func _gather(gap: float, rush: bool) -> void:
	var u := _unit([Vector3.ZERO, Vector3(gap * INCH, 0, 0)], [])
	var weapon := OPRApiClient.OPRWeapon.new()
	weapon.name = "Rifle"
	weapon.range_value = 48
	weapon.attacks = 1
	weapon.count = 2
	var data := OPRApiClient.OPRUnit.new()
	data.weapons.assign([weapon])
	u.source_type = "opr"
	u.source_data = data
	var h := CoreActivation.move_board(_sc)
	var b := CoreActivation.activation_bands(_sc, h, u, _foe, 0.0, {})
	var goal := Vector3(gap * INCH * 0.5, 0, 0)
	var adv := CoreActivation.ask_move(_sc, h, u, CoreActivation.CAP_ADVANCE, goal, null, b.advance)
	var longer := CoreActivation.ask_move(_sc, h, u, CoreActivation.CAP_RUSH, goal, null, b.rush)
	_sc._core_node_ready().release(h)
	assert_bool(adv.ok).is_true()
	assert_bool(adv.torn).is_equal(rush)
	assert_bool(longer.ok and not longer.torn).is_true()
	# Both legal when the gap is short. Only the AI preference preserves the shot.
	assert_object(_sc.activate_next_ai_unit()).is_same(u)
	var report := _sc.last_report
	assert_bool(report.regroup).is_true()
	assert_int(report.action).is_equal(AiDecision.Action.RUSH if rush else AiDecision.Action.ADVANCE)
	assert_object(_sc.best_shoot_target_now(u, false)).is_same(_foe)
	assert_bool(report.get("can_shoot", false)).is_equal(not rush)
	if not rush:
		assert_object(report.target).is_same(_foe)


func test_regroup_prefers_the_short_gather_and_can_shoot() -> void:
	_gather(3.9, false)


func test_regroup_needs_the_longer_gather_and_forgoes_the_shot() -> void:
	_gather(9.5, true)
