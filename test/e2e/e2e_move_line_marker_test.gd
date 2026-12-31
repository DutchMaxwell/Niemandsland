extends GdUnitTestSuite
## The computer's move line names the marker a plan walks to. The table drops a marker it cannot reach in the last
## round, and the search may walk there all the same: the line must name that marker, not the enemy.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const INCH := 0.0254
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


class TailChooser extends SoloController:
	var target: GameUnit
	var to_objective := false
	var marker := 0
	var acts_soon := true

	func _act(unit: GameUnit, _start: Dictionary = {}) -> Dictionary:
		var report := ActIntent.blank_report(unit)
		execute_intent({"unit": unit, "action": AiDecision.Action.ADVANCE, "target": null,
			"goal": unit_centre(unit) + Vector3(3.0 * 0.0254, 0.0, 0.0), "band_in": 6.0,
			"to_objective": to_objective, "enemy_dist_in": INF, "source": "ai"}, report)
		report["target"] = target
		report["action"] = AiDecision.Action.RUSH
		report["to_objective"] = to_objective
		report["goal_marker"] = marker
		report["target_acts_soon"] = acts_soon
		return report


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(player: int, unit_name: String, x_in: float) -> GameUnit:
	return ParityTable._make_unit(_main, SIDE.merged({"player": player, "name": unit_name, "models": 1, "x_in": x_in}),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})


func test_the_move_line_names_the_marker_the_plan_walks_to(timeout := 120000) -> void:
	var taker := _unit(2, "Taker", -6.0)
	var enemy := _unit(1, "Enemy", 30.0)
	_main.opr_army_manager.current_round = 4
	var sc: SoloController = _main.solo_controller
	# Both markers are 22" away, beyond the last round's one move: the table's own choice drops them.
	var markers := [Vector3(-6.0 * INCH, 0, 22.0 * INCH), Vector3(-6.0 * INCH, 0, -22.0 * INCH)]
	sc.objectives_provider = func() -> Array: return markers
	sc.objective_owner_of = func(_i: int) -> int: return 0
	sc.game_rounds = 4
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	sc._planner_intent = {"unit": taker, "round": 4, "target": enemy,
		"action": {"kind": AiDecision.Action.RUSH, "dest": markers[1]},
		"expectation": {"before": 0.4, "after": 0.5}, "why": "cached move"}
	assert_object(await SoloHarness.activate_one_ai(_main)).is_same(taker)
	var lines: Array = []
	for e in _main.battle_log.entries():
		var text := str((e as Dictionary)["text"])
		if text.begins_with("Taker rushes"):
			lines.append(text)
	assert_int(lines.size()).is_equal(1)
	assert_str(str(lines.front())).contains("(→ objective 2)")


## The Rush line says the target has not activated yet only when that target is the named goal, the move is not
## toward an objective, and the target really has not acted. `target_acted`, `to_objective`, `marker`: the plan.
func test_the_rush_line_names_the_target_that_has_not_activated_yet(
		target_acted: bool, to_objective: bool, marker: int, expected: String,
		test_parameters := [
			[false, false, 0, "Taker rushes (→ Target) — target has not activated yet"],
			[true, false, 0, "Taker rushes (→ Target)"],
			[false, true, 0, "Taker rushes (→ an objective)"],
			[false, false, 1, "Taker rushes (→ objective 1)"],
		]) -> void:
	var taker := _unit(2, "Taker", -6.0)
	var nearer := _unit(1, "Nearer", 10.0)
	var target := _unit(1, "Target", 30.0)
	nearer.is_activated = true
	target.is_activated = target_acted
	var sc := TailChooser.new()
	_main.add_child(sc)
	sc.setup(_main.opr_army_manager, _main.network_manager, _main.movement_range_controller)
	_main.solo_controller.queue_free()
	_main.solo_controller = sc
	sc.target = target
	sc.to_objective = to_objective
	sc.marker = marker
	SoloHarness.start(_main, [2], 1)
	sc.round_provider = func() -> int: return _main.opr_army_manager.current_round
	assert_object(await SoloHarness.activate_one_ai(_main)).is_same(taker)
	var lines: Array = []
	for e in _main.battle_log.entries():
		var text := str((e as Dictionary)["text"])
		if text.begins_with("Taker rushes"):
			lines.append(text)
	assert_int(lines.size()).is_equal(1)
	assert_str(str(lines.front())).is_equal(expected)
