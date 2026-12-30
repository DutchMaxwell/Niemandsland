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
