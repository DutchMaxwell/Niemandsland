extends GdUnitTestSuite
## A human placement stands even when warned. Practice reads that ruling at hand-over.

const Reserves := preload("res://test/support/reserve_facade.gd")

var table: SkirmishTable


func before_test() -> void:
	table = await SkirmishTable.boot(self, "S")
	await table.table_feet(Vector2(4, 4))


func after_test() -> void:
	table.teardown()
	table = null


func test_the_last_scout_is_judged_when_the_player_closes_the_phase(z: float, expected: String,
		test_parameters := [[-0.08, "past_edge"], [-0.16, ""]]) -> void:
	var facts := table.placement_lesson("P-GF-SCOUT")
	table.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	var line := table.unit("gf", 1, "Line", 1, 1, -8, -18)
	var enemy := table.unit("gf", 2, "Enemy", 1, 1, 0, 18)
	var scout := table.unit("gf", 1, "Pathfinders", 1, 1, 70, 0, {}, ["Scout"])
	scout.unit_properties.lesson_tag = "special"
	table.offer_last_scout([line, enemy])
	assert_str(facts.snapshot().get("placement_turn", {}).get("stage", "")).is_equal("scout")
	(scout.models[0] as ModelInstance).node.global_position = Vector3(0, 0, z)
	assert_bool(table.press_button("✓ Done — close the phase")).is_true()
	await table.runner.simulate_frames(4)
	var result: Dictionary = facts.snapshot().get("placements", {}).get("special", {})
	assert_str(result.get("ruling", {}).get("kind", "missing")).is_equal(expected)
	assert_bool(result.get("accepted", not expected.is_empty())).is_equal(expected.is_empty())


func test_a_warned_landing_stands_without_earning_credit(timeout := 120000) -> void:
	var facts := table.placement_lesson("P-GF-AMBUSH")
	var ambush := table.unit("gf", 1, "Destroyers", 1, 1, 70, 0, {}, ["Ambush"])
	ambush.unit_properties.merge({"ambush_reserve": true, "lesson_tag": "special"}, true)
	table.unit("gf", 2, "Sentinels", 1, 1, 0, 0, {}, ["Scout"])
	table.main.opr_army_manager.current_round = 2
	Reserves.local_arrivals(table.main, 2, 1, true)
	await table.runner.simulate_frames(4)
	assert_int(facts.snapshot().get("placement_turn", {}).get("slot", 0)).is_equal(1)
	(ambush.models[0] as ModelInstance).node.global_position = Vector3(-0.2, 0, 0)
	assert_bool(table.press_button("✓ Unit placed")).is_true()
	await table.runner.simulate_frames(8)
	assert_int(ambush.unit_properties.get("ambush_arrived_round", 0)).is_equal(2)
	var result: Dictionary = facts.snapshot().get("placements", {}).get("special", {})
	assert_bool(result.get("ruling", {}).has("gap_in")).is_true()
	assert_bool(result.get("accepted", true)).is_false()


func test_retry_restores_the_same_reserve_offer_and_round(timeout := 120000) -> void:
	SoloHarness.instant(table.main, false)
	var path := "user://practice_retry_control.nml"
	assert_int(table.main.save_manager.save_game(path)).is_equal(OK)
	var digest := FileAccess.get_sha256(path)
	var facts := table.placement_lesson("P-GF-AMBUSH", true)
	var unit := table.unit("gf", 1, "Destroyers", 1, 1, 70, 0, {}, ["Ambush"])
	unit.unit_properties.merge({"ambush_reserve": true, "lesson_tag": "special"}, true)
	var model := (unit.models[0] as ModelInstance).node
	var tray := model.global_transform
	table.unit("gf", 2, "Sentinels", 1, 1, 0, 0, {}, ["Scout"])
	table.main.opr_army_manager.current_round = 2
	Reserves.local_arrivals(table.main, 2, 1, true)
	await table.runner.simulate_frames(4)
	var offer: Dictionary = facts.snapshot().placement_turn
	model.global_position = Vector3(-0.2, 0, 0)
	assert_bool(table.press_button("✓ Unit placed")).is_true()
	await table.runner.simulate_frames(8)
	assert_bool(table.press_button("Retry placement")).is_true()
	await table.runner.simulate_frames(6)
	assert_dict(facts.snapshot().placement_turn).is_equal(offer)
	assert_dict(facts.snapshot().placements).is_empty()
	assert_bool(model.global_transform.is_equal_approx(tray)).is_true()
	assert_bool(unit.unit_properties.ambush_reserve).is_true()
	assert_bool(unit.unit_properties.has("ambush_arrived_round")).is_false()
	# A second warning at the same offer still undoes only this placement.
	model.global_position = Vector3(-0.18, 0, 0)
	assert_bool(table.press_button("✓ Unit placed")).is_true()
	await table.runner.simulate_frames(6)
	assert_bool(table.press_button("Retry placement")).is_true()
	await table.runner.simulate_frames(6)
	assert_dict(facts.snapshot().placement_turn).is_equal(offer)
	assert_bool(model.global_transform.is_equal_approx(tray)).is_true()
	model.global_position = Vector3(-0.45, 0, 0)
	assert_bool(table.press_button("✓ Unit placed")).is_true()
	await table.runner.simulate_frames(8)
	assert_bool(facts.snapshot().placements.get("special", {}).get("accepted", false)).is_true()
	assert_int(unit.unit_properties.get("ambush_arrived_round", 0)).is_equal(2)
	assert_array(table.main.opr_army_manager.get_game_units_for_player(1)).is_equal([unit])
	assert_str(FileAccess.get_sha256(path)).is_equal(digest)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_retry_last_scout_restores_every_base_and_the_same_turn(timeout := 120000) -> void:
	SoloHarness.instant(table.main, false)
	var facts := table.placement_lesson("P-GF-SCOUT", true)
	table.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	var line := table.unit("gf", 1, "Line", 1, 1, -8, -18)
	var enemy := table.unit("gf", 2, "Enemy", 1, 1, 0, 18)
	var scout := table.unit("gf", 1, "Pathfinders", 2, 1, 70, 0, {}, ["Scout"])
	scout.unit_properties.lesson_tag = "special"
	var poses := scout.models.map(func(m: ModelInstance): return m.node.global_transform)
	table.offer_last_scout([line, enemy])
	scout.models[0].node.global_position = Vector3(0, 0, -0.15)
	scout.models[1].node.global_position = Vector3(0, 0, -0.08)
	assert_bool(table.press_button("✓ Done — close the phase")).is_true()
	await table.runner.simulate_frames(4)
	assert_str(facts.snapshot().placement_turn.stage).is_equal("scout")
	assert_bool(Reserves.prompt_text(table.main).contains("Pathfinders")).is_true()
	assert_bool(table.press_button("Retry placement")).is_true()
	await table.runner.simulate_frames(4)
	assert_str(facts.snapshot().placement_turn.stage).is_equal("scout")
	for i in scout.models.size():
		assert_bool(scout.models[i].node.global_transform.is_equal_approx(poses[i])).is_true()
		scout.models[i].node.global_position = Vector3(0.05 * i, 0, -0.16)
	assert_bool(table.press_button("✓ Done — close the phase")).is_true()
	await table.runner.simulate_frames(4)
	assert_bool(facts.snapshot().placements.get("special", {}).get("accepted", false)).is_true()


func test_ordinary_deployment_can_stand_or_be_retried(retry: bool, test_parameters := [[true], [false]]) -> void:
	SoloHarness.instant(table.main, false)
	var facts := table.placement_lesson("P-AOF-AMBUSH", true)
	table.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	var enemy := table.unit("aof", 2, "Enemy", 1, 1, 0, 18)
	var reserve := table.unit("aof", 1, "Riders", 1, 1, 70, 0, {}, ["Ambush"])
	reserve.unit_properties.merge({"ambush_reserve": true, "lesson_tag": "special"}, true)
	var tray: Vector3 = reserve.models[0].node.global_position
	table.offer_main_turn([enemy])
	reserve.models[0].node.global_position = Vector3(0, 0, -0.45)
	assert_bool(await table.deploy_done(reserve)).is_true()
	assert_bool(reserve.unit_properties.ambush_reserve).is_false()
	if not retry:
		assert_bool(table.press_button("Keep placement")).is_true()
		await table.runner.simulate_frames(4)
		assert_bool(reserve.unit_properties.ambush_reserve).is_false()
		assert_str(facts.snapshot().placements.special.stage).is_equal("main")
		return
	assert_bool(table.press_button("Retry placement")).is_true()
	await table.runner.simulate_frames(4)
	assert_bool(reserve.unit_properties.ambush_reserve).is_true()
	assert_bool(reserve.models[0].node.global_position.is_equal_approx(tray)).is_true()
	assert_dict(facts.snapshot().placements).is_empty()
	assert_str(facts.snapshot().placement_turn.stage).is_equal("main")
