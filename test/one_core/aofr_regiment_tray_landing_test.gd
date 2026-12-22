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


## An AoF:R regiment of the AI, formed on its tray (frontage 5, 25 mm bases).
func _regiment(models := 10) -> Regiment:
	var side := {"game_system": "aofr", "faction_folder": "vampiric_undead", "defense": 5, "tough": 1, "z_step_in": 1.0}
	var gu := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Block", "quality": 5, "models": models,
		"x_in": 0.0, "rules": []}, true), {})
	# square 25 mm bases as the importer stores them (`base_size_round` = the longer side)
	gu.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25,
		"base_size_round": 25, "base_is_square": true}, true)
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



## From the block-move epoch the core answers with the block's pose (facing, front-edge anchor): the tray turns and stands
## there, so the table reads the same pose back and a re-rank leaves every model where it landed.
func test_from_the_block_epoch_the_tray_stands_and_turns_where_the_core_says(timeout := 120000) -> void:
	AiActRecorder.rules_epoch = 201   # PENDING_EPOCH_AOFR_BLOCK_MOVE
	var reg := _regiment()
	var gu: GameUnit = reg.game_unit
	var tray: RegimentTray = reg.tray
	var ahead := tray.facing_dir()
	var goal := _centroid(gu) + (ahead + ahead.cross(Vector3.UP)).normalized() * ADVANCE_IN * IN2M   # 45 degrees off

	var sc: SoloController = _main.solo_controller
	var h := CoreActivation.move_board(sc)
	var r := CoreActivation.ask_move(sc, h, gu, CoreActivation.CAP_ADVANCE, goal, null, 6.0)
	sc._core_node_ready().release(h)
	assert_bool(r.has("pose")).override_failure_message("the core's answer carries no block pose: %s" % [r.keys()]).is_true()
	if not r.has("pose"):
		return
	CoreActivation.land_move(sc, gu, r, 6.0, goal)

	var pose: Dictionary = r["pose"]
	var table := tray.core_pose()
	assert_float(absf(angle_difference(float(table["facing"]), float(pose["facing"])))) \
		.override_failure_message("the tray did not turn: %s vs %s" % [table["facing"], pose["facing"]]).is_less(0.001)
	assert_float((table["anchor"] as Vector3).distance_to(Vector3(pose["anchor"].x, table["anchor"].y, pose["anchor"].z))) \
		.override_failure_message("the front edge is not where the core put it: %s vs %s" % [table["anchor"], pose["anchor"]]) \
		.is_less(0.001)
	var landed: Array = gu.get_alive_models().map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	tray.reform_from_unit(gu)
	for i in landed.size():
		var at: Vector3 = (gu.get_alive_models()[i] as ModelInstance).node.global_position
		assert_float(_flat(at).distance_to(_flat(landed[i]))) \
			.override_failure_message("a re-rank moved model %d by %.2f in" % [i, _flat(at).distance_to(_flat(landed[i])) / IN2M]) \
			.is_less(0.001)


## A one-model block whose goal lies behind it turns on the spot: the core answers "not moved" with a new pose. The tray
## still turns, and the battle log names the pivot.
func test_a_one_model_block_that_only_turns_still_turns_on_the_table(timeout := 120000) -> void:
	AiActRecorder.rules_epoch = 201   # PENDING_EPOCH_AOFR_BLOCK_MOVE
	var reg := _regiment(1)
	var gu: GameUnit = reg.game_unit
	var tray: RegimentTray = reg.tray
	var goal := _centroid(gu) - tray.facing_dir() * ADVANCE_IN * IN2M

	var sc: SoloController = _main.solo_controller
	var h := CoreActivation.move_board(sc)
	var r := CoreActivation.ask_move(sc, h, gu, CoreActivation.CAP_ADVANCE, goal, null, 6.0)
	sc._core_node_ready().release(h)
	assert_bool(bool(r.get("ok", false)) and r.has("pose") and not bool(r.get("moved", true))) \
		.override_failure_message("expected a turn on the spot, got moved=%s pose=%s" % [r.get("moved"), r.get("pose")]).is_true()
	var facing0 := float(tray.core_pose()["facing"])
	sc.board_clamp_notes.clear()
	CoreActivation.land_move(sc, gu, r, 6.0, goal)

	var turned := float(tray.core_pose()["facing"])
	assert_float(absf(angle_difference(turned, float((r.get("pose", {}) as Dictionary).get("facing", facing0 + PI))))) \
		.override_failure_message("the tray did not turn: %.3f, was %.3f" % [turned, facing0]).is_less(0.001)
	assert_bool(sc.board_clamp_notes.any(func(l: String) -> bool: return l.begins_with("Pivot: Block turns"))) \
		.override_failure_message("no pivot line: %s" % [sc.board_clamp_notes]).is_true()
