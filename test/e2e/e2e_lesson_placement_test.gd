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
