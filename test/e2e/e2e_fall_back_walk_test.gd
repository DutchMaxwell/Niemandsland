extends GdUnitTestSuite
## The computer's "fall back": an Advance straight away from the nearest enemy. From epoch 277 the search names the goal the table walks
## to, so the unit stops where its gun still reaches him and fires. The cases with a given goal hold the table to what it does today.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const INCH := 0.0254
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "models": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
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
	AiActRecorder.rules_epoch = _epoch_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(player: int, called: String, x_in: float, gun: Dictionary, more := {}) -> GameUnit:
	return ParityTable._make_unit(_main, SIDE.merged({"player": player, "name": called, "x_in": x_in}).merged(more, true), gun)


func _volleys() -> int:
	return _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains("Runner fires Rifle at Foe")).size()


## Nobody tells the computer what to do: a rifle with 24" stands 20" before a strong enemy who only strikes in melee, and no marker lies on the
## table. It falls back as far as the rifle still reaches him and fires. The whole 6" would take it out of its own range.
func test_the_computer_falls_back_only_as_far_as_its_gun_reaches() -> void:
	AiActRecorder.rules_epoch = 277
	var runner := _unit(2, "Runner", 0.0, {"name": "Rifle", "range_in": 24, "attacks": 2, "count": 1, "rules": []})
	var foe := _unit(1, "Foe", -20.0, {"name": "Claws", "range_in": 0, "attacks": 12, "count": 1, "rules": []}, {"quality": 3, "tough": 6})
	var sc: SoloController = _main.solo_controller
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var from := sc.unit_centre(runner)
	assert_object(await SoloHarness.activate_one_ai(_main)).is_same(runner)
	var whys := sc.decision_log.map(func(r: Dictionary) -> String: return str(r.get("why", "")))
	assert_bool(whys.any(func(why: String) -> bool: return why.begins_with("Runner: fall back"))).override_failure_message(
		"the search chose something else:\n" + "\n".join(whys)).is_true()
	var walked := (sc.unit_centre(runner) - from) * Vector3(1, 0, 1)
	assert_float(rad_to_deg(walked.angle_to((from - sc.unit_centre(foe)) * Vector3(1, 0, 1)))).is_less(1.0)
	assert_float(walked.length() / INCH).is_equal_approx(5.0, 0.05)
	assert_int(_volleys()).override_failure_message("the volley after the walk").is_equal(1)


## `goal_in`: how far out the search's goal lies, as its menu names it: where the gun still reaches, or the table edge.
func test_a_fall_back_goes_straight_away_from_the_nearest_enemy(range_in: int, enemy: Vector2, goal_in: float, walks_in: float,
		shoots: bool, test_parameters := [[12, Vector2(-14, -4), 30.0, 6.0, false], [24, Vector2(-20, 0), 5.0, 5.0, true],
		[24, Vector2(-12, -4), 12.3, 6.0, true]]) -> void:
	var gun := {"name": "Rifle", "range_in": range_in, "attacks": 1, "count": 1, "rules": []}
	var runner := _unit(2, "Runner", 0.0, gun)
	var foe := _unit(1, "Foe", enemy.x, gun)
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
	assert_int(_volleys()).override_failure_message("the volley after the walk").is_equal(1 if shoots else 0)
