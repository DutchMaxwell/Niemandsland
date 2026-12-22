extends GdUnitTestSuite
## An AoF:R unit on a rectangular base (25 x 50 mm) reaches the rules core with its own width and depth. The importer
## keeps width x depth and stores the longer side as `base_size_round`; the capture read that longer side for both, so
## the core saw a 50 x 50 block while the tray laid out 25 x 50.
## Real: the importer's base reading, the capture, the main scene, NmlCore's move door, the tray. Constructed: the unit.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const BLOCK_EPOCH := 201   # PENDING_EPOCH_AOFR_BLOCK_MOVE

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	SoloHarness.instant(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A 10-model AoF:R regiment on the base the Army Forge recommends as `square` (e.g. "25x50"), formed on its tray.
func _regiment(square: String) -> Regiment:
	var side := {"game_system": "aofr", "faction_folder": "vampiric_undead", "defense": 5, "tough": 1, "z_step_in": 1.0}
	var gu := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Riders", "quality": 5, "models": 10,
		"x_in": 0.0, "rules": []}, true), {})
	var imported := OPRApiClient.OPRUnit.new()
	assert_bool(OPRApiClient._apply_base_recommendation(imported, {"square": square}, true)).is_true()
	gu.unit_properties.merge(imported.base_properties(), true)
	gu.unit_properties["regiment_mode"] = true
	return _main.opr_army_manager.form_regiment(gu)


func _captured_base(gu: GameUnit, epoch: int) -> Array:
	AiActRecorder.rules_epoch = epoch
	var profile := BattleSim._unit_profile(gu)
	return [int(profile["base_w_mm"]), int(profile["base_d_mm"])]


func test_from_the_block_epoch_the_capture_carries_width_and_depth() -> void:
	var rect := _regiment("25x50")
	assert_array(_captured_base(rect.game_unit, BLOCK_EPOCH)).is_equal([25, 50])
	assert_array(_captured_base(rect.game_unit, BLOCK_EPOCH - 1)).is_equal([50, 50])   # older games unchanged
	assert_array(_captured_base(_regiment("25x25").game_unit, BLOCK_EPOCH)).is_equal([25, 25])


func test_the_deployment_rows_carry_width_and_depth_too() -> void:
	var sc: SoloController = _main.solo_controller
	var gu: GameUnit = _regiment("25x50").game_unit
	AiActRecorder.rules_epoch = BLOCK_EPOCH
	assert_array((sc._deploy_base_rows(gu.get_alive_models())[0] as Array).slice(0, 3)).is_equal([false, 25, 50])
	AiActRecorder.rules_epoch = BLOCK_EPOCH - 1
	assert_array((sc._deploy_base_rows(gu.get_alive_models())[0] as Array).slice(0, 3)).is_equal([false, 50, 50])


func test_a_core_move_stands_the_models_on_the_trays_footprints(timeout := 120000) -> void:
	AiActRecorder.rules_epoch = BLOCK_EPOCH
	var reg := _regiment("25x50")
	var gu: GameUnit = reg.game_unit
	var goal := Vector3.ZERO
	for m: ModelInstance in gu.get_alive_models():
		goal += m.node.global_position / float(gu.get_alive_models().size())
	goal += reg.tray.facing_dir() * 4.0 * 0.0254

	var sc: SoloController = _main.solo_controller
	var h := CoreActivation.move_board(sc)
	var r := CoreActivation.ask_move(sc, h, gu, CoreActivation.CAP_ADVANCE, goal, null, 6.0)
	sc._core_node_ready().release(h)
	assert_bool(bool(r.get("ok", false)) and bool(r.get("moved", false))) \
		.override_failure_message("the core refused or held the Advance: %s" % [r.get("reason", "")]).is_true()
	CoreActivation.land_move(sc, gu, r, 6.0, goal)

	var at := gu.get_alive_models().map(func(m: ModelInstance) -> Vector2:
		return Vector2(m.node.global_position.x, m.node.global_position.z))
	assert_float((at[0] as Vector2).distance_to(at[1])).is_equal_approx(0.025, 0.001)   # files: the base's width
	assert_float((at[0] as Vector2).distance_to(at[5])).is_equal_approx(0.050, 0.001)   # ranks: the base's depth
