extends GdUnitTestSuite
## Unlisted practice tables must round-trip through the same save loader as a player's battle.

const Boot := preload("res://test/e2e/e2e_boot.gd")
var _before: Array
var _runner: GdUnitSceneRunner


func before_test() -> void:
	Boot.arm_harness_mode()
	_before = Boot.root_children(get_tree())


func after_test() -> void:
	Boot.free_stray_root_nodes(get_tree(), _before)
	_runner = null


func test_grimdark_ambush(timeout := 90000) -> void:
	await _load_table("gf", "Ambush", {
		"line": ["Battle Brothers", 5, 130], "special": ["Destroyers", 3, 250, "Orbital Drop"],
		"enemy_line": ["Warriors", 5, 80], "enemy_special": ["Guardians", 5, 135, "Teleport Jetpack"],
	})


func test_fantasy_ambush(timeout := 90000) -> void:
	await _load_table("aof", "Ambush", {
		"line": ["Geckos", 5, 45], "special": ["Pterodactyl Riders", 3, 120],
		"enemy_line": ["Geckos", 5, 45], "enemy_special": ["Pterodactyl Riders", 3, 120],
	})


func test_grimdark_scout(timeout := 90000) -> void:
	await _load_table("gf", "Scout", {
		"line": ["Battle Brothers", 5, 130], "special": ["Pathfinders", 5, 120, "Forward Sentries"],
		"enemy_line": ["Warriors", 5, 80], "enemy_special": ["Destroyer Snakes", 3, 220, "Elite Vanguard"],
	})


func _load_table(system: String, rule: String, roster: Dictionary) -> void:
	var path := "res://assets/tutorial/scenarios/p_%s_%s.nml" % [system, rule.to_lower()]
	assert_bool(FileAccess.file_exists(path)).override_failure_message("Missing " + path).is_true()
	if not FileAccess.file_exists(path):
		return
	_runner = scene_runner(Boot.MAIN_SCENE)
	var main := _runner.scene()
	await Boot.settle(get_tree(), 6)
	assert_int(await main.save_manager.load_game(path)).is_equal(OK)
	await Boot.settle(get_tree())
	_check_table(main, system, rule, roster)
	var copy := "user://practice_%s_%s_%d.nml" % [system, rule, OS.get_process_id()]
	assert_int(main.save_manager.save_game(copy)).is_equal(OK)
	assert_int(await main.save_manager.load_game(copy)).is_equal(OK)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(copy))
	await Boot.settle(get_tree())
	_check_table(main, system, rule, roster)


func _check_table(main: Node, system: String, rule: String, roster: Dictionary) -> void:
	var manager: OPRArmyManager = main.opr_army_manager
	assert_str(manager.table_system).is_equal(system)
	assert_int(manager.game_phase).is_equal(OPRArmyManager.GamePhase.DEPLOYMENT)
	assert_int(manager.current_round).is_equal(1)
	assert_array(main.terrain_overlay.get_objective_owners()).is_equal([0, 0, 0])
	var markers: Array = main.terrain_overlay.get_objectives()
	assert_int(markers.size()).is_equal(3)
	for i in markers.size():
		var marker: Vector3 = markers[i]
		assert_float(marker.x / 0.0254).is_equal_approx((i - 1) * 14.0, 0.01)
		assert_float(marker.z).is_equal_approx(0.0, 0.0001)
	var remaining := roster.duplicate()
	for unit: GameUnit in manager.get_all_game_units():
		var tag := str(unit.unit_properties.get("lesson_tag", ""))
		assert_bool(remaining.has(tag)).override_failure_message("Unexpected or duplicate unit " + tag).is_true()
		if not remaining.has(tag):
			continue
		var expected: Array = remaining[tag]
		remaining.erase(tag)
		assert_str(unit.get_name()).is_equal(expected[0])
		assert_int(unit.get_alive_count()).is_equal(expected[1])
		assert_int(unit.get_cost()).is_equal(expected[2])
		assert_int(int(unit.unit_properties.player_id)).is_equal(2 if tag.begins_with("enemy_") else 1)
		assert_str(unit.unit_properties.game_system).is_equal(system)
		assert_bool(CoherencyChecker.check_unit_coherency(unit).valid).override_failure_message(tag).is_true()
		assert_bool(unit.has_special_rule(rule)).is_equal(tag.ends_with("special"))
		if expected.size() > 3:
			assert_array(unit.unit_properties.item_grants.get(expected[3], [])).contains([rule])
		else:
			assert_dict(unit.unit_properties.item_grants).is_empty()
	assert_that(remaining).is_empty()


func test_fantasy_scout(timeout := 90000) -> void:
	await _load_table("aof", "Scout", {
		"line": ["Geckos", 5, 45], "special": ["Chameleons", 5, 110],
		"enemy_line": ["Geckos", 5, 45], "enemy_special": ["Chameleons", 5, 110],
	})
