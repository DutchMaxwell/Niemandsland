extends GdUnitTestSuite
## A core move of an AoF:R regiment lands on its tray. The AI's move landing (`CoreActivation.land_move` ->
## `SoloController._apply_model_positions`) writes each member's world position, but the members are children of the
## RegimentTray and the tray stays where it stood. The next re-rank (`apply_regiment_wounds` -> `RegimentTray.reform`)
## lays the members out around the unmoved tray again, so the block jumps back to where the move began.
## Real: the main scene, NmlCore, the move door (`ask_move` + `land_move`), the tray. Constructed: the unit.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const IN2M := 0.0254
const ADVANCE_IN := 4.0   # the goal ahead of the block, inches (Advance 6" in AoF:R v3.5.1 p.7)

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


static func _centroid(unit: GameUnit) -> Vector3:
	var c := Vector3.ZERO
	var alive := unit.get_alive_models()
	for m: ModelInstance in alive:
		c += m.node.global_position
	c /= float(maxi(alive.size(), 1))
	return Vector3(c.x, 0.0, c.z)


static func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


## A 10-model AoF:R regiment of the AI, formed on its tray (frontage 5, 25 mm bases).
func _regiment() -> Regiment:
	var side := {"game_system": "aofr", "faction_folder": "vampiric_undead", "defense": 5, "tough": 1, "z_step_in": 1.0}
	var gu := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Block", "quality": 5, "models": 10,
		"x_in": 0.0, "rules": []}, true), {})
	gu.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	return _main.opr_army_manager.form_regiment(gu)


func test_an_ai_advance_of_a_regiment_lands_on_its_tray(timeout := 120000) -> void:
	var reg := _regiment()
	assert_object(reg).is_not_null()
	var gu: GameUnit = reg.game_unit
	var tray: RegimentTray = reg.tray
	var tray0 := _flat(tray.global_position)
	var c0 := _centroid(gu)
	var goal := c0 + tray.facing_dir() * ADVANCE_IN * IN2M

	var sc: SoloController = _main.solo_controller
	var h := CoreActivation.move_board(sc)
	var r := CoreActivation.ask_move(sc, h, gu, CoreActivation.CAP_ADVANCE, goal, null, 6.0)
	sc._core_node_ready().release(h)
	assert_bool(bool(r.get("ok", false)) and bool(r.get("moved", false))) \
		.override_failure_message("the core refused or held the Advance: %s" % r).is_true()
	CoreActivation.land_move(sc, gu, r, 6.0, goal)
	var tray1 := _flat(tray.global_position)
	var c1 := _centroid(gu)

	SoloHarness.pooled_wounds(_main, gu, 1)   # one casualty: the back rank closes up (AoF:R v3.5.1 p.9)
	var tray2 := _flat(tray.global_position)
	var c2 := _centroid(gu)
	var report := "tray %s -> %s -> %s; centroid %s -> %s -> %s (in: moved %.2f, tray off centroid %.2f, wound jump %.2f)" % [
		tray0, tray1, tray2, c0, c1, c2, c1.distance_to(c0) / IN2M, tray1.distance_to(c1) / IN2M, c2.distance_to(c1) / IN2M]
	print("tray landing: ", report)

	assert_float(c1.distance_to(c0) / IN2M).override_failure_message("the core did not move the members: " + report) \
		.is_greater(1.0)
	assert_float(tray1.distance_to(c1)).override_failure_message("the tray stayed behind its members: " + report) \
		.is_less(0.001)
	# A casualty closes the ranks from the back: the block's centre may shift by half a rank, never back to the start.
	assert_float(c2.distance_to(c1) / IN2M).override_failure_message("the re-rank snapped the block back: " + report) \
		.is_less(1.0)

