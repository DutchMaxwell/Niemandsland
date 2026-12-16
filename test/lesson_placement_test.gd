extends GdUnitTestSuite
## Drive the lesson observer with actual turn and warning results. Two units wait on each side.

class Table extends Node:
	signal lesson_deploy_turn(previous: int, step: Dictionary)
	signal lesson_placement_turn(stage: String, slot: int, round_number: int, ready: Array)
	signal lesson_placement_result(stage: String, unit: GameUnit, ruling: Dictionary)


var table: Table
var facts: LessonFacts
var core: Object


func before_test() -> void:
	table = auto_free(Table.new())
	facts = LessonFacts.new()
	facts.setup({"main": table, "deployment_practice": true})
	core = ClassDB.instantiate("NmlCore")


func _unit(slot: int, tag: String) -> GameUnit:
	var unit: GameUnit = auto_free(GameUnit.new())
	unit.unit_id = tag
	unit.unit_properties = {"player_id": slot, "lesson_tag": tag, "name": tag}
	return unit


func _key(unit: GameUnit) -> String:
	return str(unit.get_instance_id())


func test_both_armies_get_each_landing_once(first: int, test_parameters := [[2], [1]]) -> void:
	var pools := [[_unit(1, "a"), _unit(1, "b")], [_unit(2, "c"), _unit(2, "d")]]
	var last := 0
	var order := []
	var previous := facts.snapshot()
	for turn in 4:
		var held := []
		for pool: Array in pools:
			held.append(pool.map(func(unit: GameUnit) -> Dictionary: return {"key": _key(unit)}))
		var query := {"round": 2, "opener": first, "last": last if last else null, "held": held}
		var step: Dictionary = core.call("arrival_turn", JSON.stringify(query))
		last = int(step.slot)
		table.lesson_placement_turn.emit("ambush", last, 2, Array(step.ready))
		var offered: Dictionary = facts.snapshot().get("placement_turn", {})
		order.append(offered.get("slot", 0))
		var unit: GameUnit = pools[last - 1].pop_front()
		assert_array(offered.get("ready", [])).contains([_key(unit)])
		table.lesson_placement_result.emit("ambush", unit, {})
		table.lesson_placement_result.emit("ambush", unit, {})
		var current: Dictionary = facts.snapshot().get("placements", {})
		assert_int(current.size()).is_equal(turn + 1)
		assert_bool(current.get(unit.unit_id, {}).get("accepted", false)).is_true()
		assert_int(previous.get("placements", {}).size()).is_equal(turn)
		previous = facts.snapshot()
	assert_array(order).is_equal([first, 3 - first, first, 3 - first])


func test_warned_landing_cannot_be_replaced_by_a_duplicate_or_a_pass() -> void:
	var unit := _unit(1, "special")
	table.lesson_placement_turn.emit("ambush", 1, 2, [_key(unit)])
	var warning: Dictionary = core.call("arrival_warning", 9.0, [[8.9, 0.0]], false)
	assert_bool(warning.is_empty()).is_false()
	table.lesson_placement_result.emit("ambush", unit, warning)
	table.lesson_placement_result.emit("ambush", unit, {})
	table.lesson_placement_turn.emit("ambush", 2, 2, [])
	var row: Dictionary = facts.snapshot().get("placements", {}).get("special", {})
	assert_bool(row.get("accepted", true)).is_false()
	assert_int(row.get("round", 0)).is_equal(2)
	assert_dict(row.get("ruling", {})).is_equal(warning)


func test_offers_do_not_count_as_landings_and_a_waiver_is_not_a_breach() -> void:
	var unit := _unit(1, "special")
	var other := _unit(1, "other")
	table.lesson_placement_turn.emit("ambush", 1, 2, [_key(unit)])
	table.lesson_placement_result.emit("ambush", other, {})
	table.lesson_placement_turn.emit("ambush", 1, 3, [_key(unit)])
	assert_dict(facts.snapshot().get("placements", {})).is_empty()
	var waiver: Dictionary = core.call("arrival_warning", 9.0, [[8.9, 0.0]], true)
	assert_bool(waiver.waived).is_true()
	table.lesson_placement_result.emit("ambush", unit, waiver)
	var row: Dictionary = facts.snapshot().get("placements", {}).get("special", {})
	assert_bool(row.get("accepted", false)).is_true()
	assert_int(row.get("round", 0)).is_equal(3)
	assert_dict(row.get("ruling", {})).is_equal(waiver)


func test_scout_offer_follows_roll_off_and_keeps_the_last_base_breach() -> void:
	var turn := {"first": 2, "last": 2, "stage": "main", "main_total": [0, 0], "scouts_total": [1, 1]}
	var step: Dictionary = core.call("deploy_turn", JSON.stringify(turn))
	table.lesson_placement_turn.emit(step.stage, step.slot, 1, [])
	var offered: Dictionary = facts.snapshot().get("placement_turn", {})
	assert_str(offered.get("stage", "")).is_equal("scout")
	assert_int(offered.get("slot", 0)).is_equal(2)
	turn.stage = "scout"
	turn.scouts_total = [1, 0]
	step = core.call("deploy_turn", JSON.stringify(turn))
	table.lesson_placement_turn.emit(step.stage, step.slot, 1, [])
	var unit := _unit(1, "special")
	var bases := [[0, -0.14, 0.016, false, 0, 0, 0], [0, -0.08, 0.016, false, 0, 0, 0]]
	var q := {"unit": bases, "scout": true, "enemies": [], "enemy_facts": [], "epoch": AiActRecorder.rules_epoch,
		"area": "edge", "board_d_in": 48.0, "neg_z": true, "zones": []}
	var warning: Dictionary = core.call("deploy_break", JSON.stringify(q))
	assert_str(warning.get("kind", "")).is_equal("past_edge")
	table.lesson_placement_result.emit(step.stage, unit, warning)
	var row: Dictionary = facts.snapshot().get("placements", {}).get("special", {})
	assert_bool(row.get("accepted", true)).is_false()
	assert_str(row.get("stage", "")).is_equal("scout")
	assert_dict(row.get("ruling", {})).is_equal(warning)
