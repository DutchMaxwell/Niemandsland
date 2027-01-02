extends GdUnitTestSuite
## The computer plays the search's "fall back": an Advance to a goal straight away from the nearest enemy. On the table the unit
## walks to that goal, straight away from him, and still fires where the goal keeps him in range.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const INCH := 0.0254
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "models": 1, "z_step_in": 1.2, "game_system": "gf",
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
	SoloHarness.start(_main, [1, 2], 1)   # both seats are the computer's: nobody is asked for a save
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## `goal_in`: how far out the search's goal lies, as its menu names it: where the gun still reaches, or the table edge.
func test_a_fall_back_goes_straight_away_from_the_nearest_enemy(range_in: int, enemy: Vector2, goal_in: float, walks_in: float,
		shoots: bool, test_parameters := [[12, Vector2(-14, -4), 30.0, 6.0, false], [24, Vector2(-20, 0), 3.75, 3.75, true],
		[24, Vector2(-12, -4), 11.1, 6.0, true]]) -> void:
	var gun := {"name": "Rifle", "range_in": range_in, "attacks": 1, "count": 1, "rules": []}
	var runner := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Runner", "x_in": 0.0}), gun)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Foe", "x_in": enemy.x}), gun)
	foe.models[0].node.global_position.z = runner.models[0].node.global_position.z + enemy.y * INCH
	var sc: SoloController = _main.solo_controller
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	sc._peeked_unit = runner   # keeps the pick below: the search does not choose again
	var from := sc.unit_centre(runner)
	var away := (from - sc.unit_centre(foe)) * Vector3(1, 0, 1)
	sc._planner_intent = {"unit": runner, "round": sc._current_round(), "target": null,
		"action": {"kind": AiDecision.Action.ADVANCE, "dest": from + away.normalized() * goal_in * INCH},
		"expectation": {"before": 0.4, "after": 0.5}, "why": "fall back"}
	assert_object(await SoloHarness.activate_one_ai(_main)).is_same(runner)
	var walked := (sc.unit_centre(runner) - from) * Vector3(1, 0, 1)
	assert_float(walked.length() / INCH).is_equal_approx(walks_in, 0.05)
	assert_float(rad_to_deg(walked.angle_to(away))).override_failure_message(
		"walked %.1f degrees off the straight way back" % rad_to_deg(walked.angle_to(away))).is_less(1.0)
	var shots: Array = _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains("Runner fires Rifle at Foe"))
	assert_int(shots.size()).override_failure_message("the volley after the walk").is_equal(1 if shoots else 0)
