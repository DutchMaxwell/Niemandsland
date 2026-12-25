extends GdUnitTestSuite
## GF/AoF 3.6.1 pp. 1-2 Shooting: one volley uses every ranged weapon a model in range and line of sight may fire.
## The rules core decides why an armed unit has no shot and whether a unit is held this round;
## `SoloController._no_shot_reason` only words the answer, and `_held_now` / `main._solo_unit_held`
## ask the core instead of reading the round stamp themselves.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const _DICE_DIR := "user://no_shot_explanation_door_dice"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _core_before: Object
var _epoch_before: int


class ReasonProbe extends NmlCore:
	var reason_answer: Dictionary = {}
	var held_answer := false
	var reason_asks: Array = []
	var held_asks: Array = []
	@warning_ignore("native_method_override")
	func no_shot_reason(has_board, base_range_in, candidates, sight):
		reason_asks.append({"has_board": has_board, "base_range_in": base_range_in,
			"candidates": candidates.duplicate(true), "sight": sight.is_valid()})
		return reason_answer
	@warning_ignore("native_method_override")
	func unit_held(moved_round, round):
		held_asks.append([moved_round, round])
		return held_answer


func before_test() -> void:
	_core_before = AiEv.core
	_epoch_before = AiActRecorder.rules_epoch
	RulesRegistry.reset_cache()
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)


func after_test() -> void:
	AiEv.core = _core_before
	AiActRecorder.rules_epoch = _epoch_before
	_clear_dice_dir()
	AiDiceRecorder.close()
	OS.set_environment("NML_DICE_DUMP", "")
	RulesRegistry.reset_cache()
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _arm(pid: int, unit_name: String, at: Vector3, weapons: Array = []) -> GameUnit:
	var u := Boot.make_unit(_main, pid, unit_name, [at])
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
	u.unit_properties.merge({"game_system": "gf", "faction_folder": "testfac", "special_rules": []}, true)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _clear_dice_dir() -> void:
	var dir := ProjectSettings.globalize_path(_DICE_DIR)
	var d := DirAccess.open(dir)
	if d != null:
		for f in d.get_files():
			d.remove(f)
	DirAccess.remove_absolute(dir)


func test_the_no_shot_words_follow_the_core_answer() -> void:
	var sc: SoloController = _main.solo_controller
	var shooter := _arm(2, "Shooter", Vector3.ZERO)
	var dead := _arm(1, "Dead", Vector3(30.0 * INCH, 0, 0))
	dead.models[0].is_alive = false
	var reserve := _arm(1, "Reserve", Vector3(31.0 * INCH, 0, 0))
	reserve.unit_properties["ambush_reserve"] = true
	var host := _arm(1, "Host", Vector3(40.0 * INCH, 0, 0))
	var hero := _arm(1, "Hero", Vector3(40.0 * INCH, 0, 0))
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	_arm(1, "Far", Vector3(60.0 * INCH, 0, 0))
	var probe := ReasonProbe.new()
	var real := AiEv.core
	AiEv.core = probe
	probe.reason_answer = {"cause": "no_line_of_sight", "count": 7, "nearest_in": 0.0, "range_in": 12}
	var text := sc._no_shot_reason(shooter, 12)
	AiEv.core = real
	assert_str(text).override_failure_message("the refusal wording ignored the core answer").is_equal(
		"7 enemies in range but none in line of sight")
	assert_array(probe.reason_asks).has_size(1)
	if not probe.reason_asks.is_empty():
		var ask: Dictionary = probe.reason_asks[0]
		assert_bool(bool(ask.get("has_board", false))).is_true()
		assert_int(int(ask.get("base_range_in", 0))).is_equal(12)
		var rows: Array = ask.get("candidates", []) as Array
		assert_array(rows).has_size(5)
		if rows.size() == 5:
			assert_bool(bool((rows[0] as Dictionary).get("destroyed", false))).is_true()
			assert_bool(bool((rows[1] as Dictionary).get("reserve", false))).is_true()
			assert_bool(bool((rows[3] as Dictionary).get("attached", false))).is_true()
			assert_bool(bool((rows[4] as Dictionary).get("destroyed", true))).is_false()
		assert_bool(bool(ask.get("sight", false))).is_true()
	var cases := [
		[{"cause": "no_enemies", "count": 0, "nearest_in": 0.0, "range_in": 12}, "no enemies"],
		[{"cause": "empty", "count": 0, "nearest_in": 0.0, "range_in": 12}, "no enemies on the table"],
		[{"cause": "no_line_of_sight", "count": 1, "nearest_in": 0.0, "range_in": 12},
			"1 enemy in range but none in line of sight"],
		[{"cause": "out_of_reach", "count": 0, "nearest_in": 7.46, "range_in": 12},
			"nearest enemy 7.5\" away, weapon reach 12\""],
	]
	AiEv.core = probe
	for c in cases:
		probe.reason_answer = c[0] as Dictionary
		assert_str(sc._no_shot_reason(shooter, 12)).override_failure_message(str(c[0])).is_equal(str(c[1]))
	AiEv.core = real


func test_a_missing_board_asks_the_core_for_the_no_enemies_reason() -> void:
	var sc: SoloController = _main.solo_controller
	var shooter := _arm(2, "Shooter", Vector3.ZERO)
	var army := sc.army_manager
	sc.army_manager = null
	var probe := ReasonProbe.new()
	probe.reason_answer = {"cause": "no_enemies", "count": 0, "nearest_in": 0.0, "range_in": 12}
	var real := AiEv.core
	AiEv.core = probe
	var text := sc._no_shot_reason(shooter, 12)
	AiEv.core = real
	sc.army_manager = army
	assert_str(text).is_equal("no enemies")
	assert_array(probe.reason_asks).has_size(1)
	if not probe.reason_asks.is_empty():
		var ask: Dictionary = probe.reason_asks[0]
		assert_bool(bool(ask.get("has_board", true))).is_false()
		assert_array(ask.get("candidates", [1]) as Array).is_empty()


func test_held_reads_ask_the_core_and_not_the_local_stamp() -> void:
	var sc: SoloController = _main.solo_controller
	var unit := _arm(2, "Mover", Vector3.ZERO)
	unit.unit_properties.erase("moved_round")
	_main.opr_army_manager.current_round = 3
	var probe := ReasonProbe.new()
	probe.held_answer = false
	var real := AiEv.core
	AiEv.core = probe
	var target_held := sc._held_now(unit)
	var table_held := SoloHarness.unit_held(_main, unit)
	AiEv.core = real
	assert_bool(target_held).override_failure_message("the target context ignored the core's held answer").is_false()
	assert_bool(table_held).override_failure_message("the table twin ignored the core's held answer").is_false()
	assert_array(probe.held_asks).is_equal([[-1, 3], [-1, 3]])
	unit.unit_properties["moved_round"] = 3
	probe.held_asks.clear()
	probe.held_answer = true
	AiEv.core = probe
	target_held = sc._held_now(unit)
	table_held = SoloHarness.unit_held(_main, unit)
	AiEv.core = real
	assert_bool(target_held).is_true()
	assert_bool(table_held).is_true()
	assert_array(probe.held_asks).is_equal([[3, 3], [3, 3]])


func test_the_real_core_explains_out_of_reach_empty_board_and_blocked_sight() -> void:
	var sc: SoloController = _main.solo_controller
	var shooter := _arm(2, "Shooter", Vector3.ZERO, [{"name": "Rifle", "range": 12}])
	assert_str(sc._no_shot_reason(shooter, 12)).is_equal("no enemies on the table")
	var host := _arm(1, "DeadHost", Vector3(20.0 * INCH, 0, 0))
	var hero := _arm(1, "Hero", Vector3(20.0 * INCH, 0, 0))
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	host.models[0].is_alive = false
	var reserve := _arm(1, "Reserve", Vector3(21.0 * INCH, 0, 0))
	reserve.unit_properties["ambush_reserve"] = true
	var dead := _arm(1, "Dead", Vector3(22.0 * INCH, 0, 0))
	dead.models[0].is_alive = false
	var gap_hero := sc.shoot_reach_gap_in(shooter, hero,
		MoveIntent.distance_inches(sc.unit_centre(shooter), sc.unit_centre(hero)))
	assert_str(sc._no_shot_reason(shooter, 12)).is_equal(
		"nearest enemy %.1f\" away, weapon reach 12\"" % gap_hero)
	hero.models[0].is_alive = false
	assert_str(sc._no_shot_reason(shooter, 12)).is_equal("no enemies on the table")
	hero.models[0].is_alive = true
	AiActRecorder.rules_epoch = 198
	assert_str(sc._no_shot_reason(shooter, 12)).is_equal("no enemies on the table")
	AiActRecorder.rules_epoch = _epoch_before
	hero.models[0].is_alive = false
	var far := _arm(1, "Far", Vector3(40.0 * INCH, 0, 0))
	var gap_far := sc.shoot_reach_gap_in(shooter, far,
		MoveIntent.distance_inches(sc.unit_centre(shooter), sc.unit_centre(far)))
	assert_str(sc._no_shot_reason(shooter, 12)).is_equal(
		"nearest enemy %.1f\" away, weapon reach 12\"" % gap_far)
	var near1 := _arm(1, "Near1", Vector3(8.0 * INCH, 0, 0))
	var near2 := _arm(1, "Near2", Vector3(10.0 * INCH, 0, 0))
	sc.unit_los_checker = func(_s, t): return t != near1 and t != near2
	assert_str(sc._no_shot_reason(shooter, 12)).is_equal("2 enemies in range but none in line of sight")
	sc.unit_los_checker = func(_s, t): return t != near2
	assert_str(sc._no_shot_reason(shooter, 12)).is_equal("1 enemy in range but none in line of sight")
	sc.unit_los_checker = func(_s, t): return true
	var gap_near1 := sc.shoot_reach_gap_in(shooter, near1,
		MoveIntent.distance_inches(sc.unit_centre(shooter), sc.unit_centre(near1)))
	var gap_near2 := sc.shoot_reach_gap_in(shooter, near2,
		MoveIntent.distance_inches(sc.unit_centre(shooter), sc.unit_centre(near2)))
	var nearest := minf(gap_far, minf(gap_near1, gap_near2))
	assert_str(sc._no_shot_reason(shooter, 12)).is_equal(
		"nearest enemy %.1f\" away, weapon reach 12\"" % nearest)
	sc.unit_los_checker = Callable()


func test_explaining_a_refusal_changes_no_stamp_and_emits_no_die() -> void:
	var sc: SoloController = _main.solo_controller
	var shooter := _arm(2, "Shooter", Vector3.ZERO, [{"name": "Rifle", "range": 12}])
	shooter.unit_properties["moved_round"] = 1
	var enemy := _arm(1, "Enemy", Vector3(50.0 * INCH, 0, 0))
	_clear_dice_dir()
	var dir := ProjectSettings.globalize_path(_DICE_DIR)
	DirAccess.make_dir_recursive_absolute(dir)
	OS.set_environment("NML_DICE_DUMP", dir)
	AiDiceRecorder._checked = false
	AiDiceRecorder._stream = null
	AiDiceRecorder._count = 0
	var before_props := shooter.unit_properties.duplicate(true)
	var before_enemy := enemy.unit_properties.duplicate(true)
	var before_held := sc._held_now(shooter)
	var before_table_held := SoloHarness.unit_held(_main, shooter)
	sc._no_shot_reason(shooter, 12)
	var after_held := sc._held_now(shooter)
	var after_table_held := SoloHarness.unit_held(_main, shooter)
	assert_dict(shooter.unit_properties).is_equal(before_props)
	assert_dict(enemy.unit_properties).is_equal(before_enemy)
	assert_bool(after_held).is_equal(before_held)
	assert_bool(after_table_held).is_equal(before_table_held)
	assert_bool(FileAccess.file_exists(dir.path_join("dice.jsonl"))) \
		.override_failure_message("a refusal explanation must not emit a die").is_false()
