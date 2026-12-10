extends GdUnitTestSuite
## DOOR-R: the shooting reach the AI and the previews read is the rules core's (`NmlCore.shoot_reach` through
## `CoreActivation.shoot_reach`), the same `sight_def` the volley's own gate measures. The case that tells the two
## apart: army books 3.6.1 Ranged Shrouding ("as long as they haven't activated and moved during their activation this
## round") - a target that moved in its own activation this round no longer cuts a shooter's reach. The table's copy
## never had that gate, so on it the AI's target pick and the hover note still cut a 24" rifle to 20".

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

const IN2M := 0.0254
const EDGE_SLACK_IN := 2.0 * 0.016 / IN2M

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _armed(pid: int, unit_name: String, at: Vector3, weapons: Array) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [at])
	(u.models[0] as ModelInstance).model_index = 0
	var ws: Array[OPRApiClient.OPRWeapon] = []
	for wd in weapons:
		var w := OPRApiClient.OPRWeapon.new()
		w.name = str((wd as Dictionary)["name"])
		w.range_value = int((wd as Dictionary)["range"])
		w.attacks = 2
		w.count = 1
		ws.append(w)
	var src := OPRApiClient.OPRUnit.new()
	src.weapons = ws
	u.source_type = "opr"
	u.source_data = src
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## A 24" rifle (player 1) and a GF Dark Brothers "Shrouded" target (3.6.1: -4" to a min. of 6", unmoved-gated) 22" away,
## edge to edge, in round 2. `moved_round`: the round the target last moved in its own activation (-1 = never).
func _line(moved_round: int) -> Array:
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	var gunner := _armed(1, "Gunner", Vector3.ZERO, [{"name": "Rifle", "range": 24}])
	var target := _armed(2, "Shade", Vector3((22.0 + EDGE_SLACK_IN) * IN2M, 0, 0), [])
	target.unit_properties["game_system"] = "gf"
	target.unit_properties["faction_folder"] = "dark_brothers"
	target.unit_properties["special_rules"] = ["Shrouded"]
	if moved_round >= 0:
		target.unit_properties["act_moved_round"] = moved_round
	return [gunner, target]


func test_a_moved_shrouded_target_is_in_the_ai_reach() -> void:
	var line := _line(2)
	var picked: GameUnit = _main.solo_controller.best_shoot_target_now(line[0])
	assert_object(picked) \
		.override_failure_message("the AI's target pick still cut the rifle to 20\" against a target that moved this round") \
		.is_same(line[1])
	assert_float(CoreActivation.reach_vs(_main.solo_controller, 24.0, line[1])).is_equal(24.0)


## The hover note reads this seam with no shooter (`shoot_reach(sc, null, hovered, raw)`).
func test_a_moved_shrouded_target_leaves_the_hover_reach_uncut() -> void:
	var line := _line(2)
	var r := CoreActivation.shoot_reach(_main.solo_controller, null, line[1], 24.0)
	assert_float(float(r["reach_in"])).is_equal(24.0)
	assert_str(str(r["shroud"])).is_equal("")


func test_an_unmoved_shrouded_target_still_cuts_the_reach() -> void:
	var line := _line(-1)
	assert_object(_main.solo_controller.best_shoot_target_now(line[0])).is_null()
	var r := CoreActivation.shoot_reach(_main.solo_controller, line[0], line[1], 24.0)
	assert_float(float(r["reach_in"])).is_equal(20.0)
	assert_str(str(r["shroud"])).is_equal("Shrouded")
	assert_float(float(r["aircraft_cut_in"])).is_equal(0.0)


func test_an_aircraft_target_takes_twelve_inches_first() -> void:
	var line := _line(-1)
	(line[1] as GameUnit).unit_properties["special_rules"] = ["Aircraft"]
	var r := CoreActivation.shoot_reach(_main.solo_controller, line[0], line[1], 24.0)
	assert_float(float(r["aircraft_cut_in"])).is_equal(12.0)
	assert_float(float(r["reach_in"])).is_equal(12.0)
	assert_int(CoreActivation.range_bonus_in(_main.solo_controller, line[0])).is_equal(0)


func test_royal_legion_is_the_shooters_bonus_and_folds_in_before_the_cut() -> void:
	var line := _line(-1)
	(line[0] as GameUnit).unit_properties.merge({"special_rules": ["Royal Legion"], "game_system": "aof",
		"faction_folder": "mummified_undead"}, true)
	assert_int(CoreActivation.range_bonus_in(_main.solo_controller, line[0])).is_equal(4)
	var r := CoreActivation.shoot_reach(_main.solo_controller, line[0], line[1], 24.0, true)
	assert_float(float(r["bonus_in"])).is_equal(4.0)
	assert_float(float(r["reach_in"])).is_equal(24.0)   # 24 + 4 = 28, shrouded -4
