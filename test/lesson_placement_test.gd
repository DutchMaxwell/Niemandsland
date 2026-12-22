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


func test_warned_ordinary_deployment_cannot_earn_credit() -> void:
	var ordinary := _step("P-GF-AMBUSH", "ordinary")
	var lines := {"line": {"stage": "main", "accepted": false},
		"enemy_line": {"stage": "main", "accepted": true}}
	var now := {"placements": lines}
	assert_bool(LessonChecks.passes(ordinary, now, {})).is_false()
	lines.line.accepted = true
	assert_bool(LessonChecks.passes(ordinary, now, {})).is_true()
	lines.special = {"stage": "main", "accepted": true}
	assert_bool(LessonChecks.passes(ordinary, now, {})).is_false()


func test_ambush_must_stay_at_the_landing_marker_through_arrival() -> void:
	var arrival := _step("P-GF-AMBUSH", "arrival")
	var base := {"tags": {"special": {"obj_dist_in": [2.0, 18.0]}}}
	var unit := {"arrival_round": 2, "obj_dist_in": [18.0, 2.0], "shaken": false}
	var now := {"last_score": {"round": 2, "previous": [0, 0], "owners": [0, 0],
		"tags": {"special": unit}}}
	assert_bool(LessonChecks.passes(arrival, now, base)).is_false()
	unit.obj_dist_in = [2.0, 18.0]
	assert_bool(LessonChecks.passes(arrival, now, base)).is_true()


# Use doubles directly for equality. The table stores model positions as single precision.
# GF and AoF Core Rules 3.6.1 p.2 Ambush.
func test_ambush_landing_uses_the_unrounded_core_decision(gap_in: float, waiver: bool, accepted: bool,
		test_parameters := [[8.9999, false, false], [9.0, false, false], [9.0001, false, true], [9.0, true, true]]) -> void:
	var unit := _unit(1, "special")
	table.lesson_placement_turn.emit("ambush", 1, 2, [_key(unit)])
	var ruling: Dictionary = core.call("arrival_warning", 9.0, [[gap_in, 0.0]], waiver)
	table.lesson_placement_result.emit("ambush", unit, ruling)
	var now := facts.snapshot()
	now.tags.special = {"arrival_round": 2, "obj_dist_in": [2.0]}
	for id in ["P-GF-AMBUSH", "P-AOF-AMBUSH"]:
		var landing := _step(id, "landing")
		now.objective_owner_0 = 0
		assert_bool(LessonChecks.passes(landing, now, {})).is_equal(accepted)
		now.objective_owner_0 = 2
		assert_bool(LessonChecks.passes(landing, now, {})).is_false()


func test_ambush_cannot_finish_on_the_wrong_marker_or_round(id: String,
		test_parameters := [["P-GF-AMBUSH"], ["P-AOF-AMBUSH"]]) -> void:
	var later := _step(id, "later")
	var arrival := {"round": 2, "previous": [0, 0], "owners": [0, 0],
		"tags": {"special": {"arrival_round": 2, "obj_dist_in": [2.0, 18.0], "shaken": false}}}
	var base := {"last_score": arrival}
	assert_bool(LessonChecks.passes(later, base, base)).is_false()
	var next := arrival.duplicate(true)
	var now := {"last_score": next}
	next.round = 3
	next.owners = [0, 1]
	next.tags.special.obj_dist_in = [18.0, 2.0]
	assert_bool(LessonChecks.passes(later, now, base)).is_false()
	next.owners = [1, 0]
	next.tags.special.obj_dist_in = [2.0, 18.0]
	assert_bool(LessonChecks.passes(later, now, base)).is_true()
	next.round = 4
	assert_bool(LessonChecks.passes(later, now, base)).is_false()


func _step(id: String, key: String) -> Dictionary:
	for step: Dictionary in SpielschuleLessons.steps_for(id):
		if step.id == key:
			return step
	return {}


# GF and AoF Core Rules 3.6.1 p.2 Scout. Distances are measured between base edges.
func test_scout_band_and_enemy_boundaries(rim_over_in: float, gap_in: float, enemy_scout: bool, kind: String,
		test_parameters := [
			[0.0, 9.0001, false, ""], [0.0001, 9.0001, false, "past_edge"],
			[0.0, 8.9999, false, "scout_gap"], [0.0, 9.0, false, "scout_gap"],
			[0.0, 8.9999, true, ""], [0.0, 9.0, true, ""], [0.0, 9.0001, true, ""],
		]) -> void:
	# Two bases in metres. Only the trailing rim reaches the outer boundary.
	var rear_z := -3.0 * 0.0254 - 0.0125 + rim_over_in * 0.0254
	var bases := [[-0.05, -0.14, 0.0125, false, 0, 0, 0], [0, rear_z, 0.0125, false, 0, 0, 0]]
	# At 17/64 m the centre separation survives conversion to f32 exactly.
	# Keep both radii fixed in metres for all three probes and the Scout exception.
	var enemy_x := 0.265625 + (gap_in - 9.0) * 0.0254
	var q := {"unit": bases, "scout": true, "enemies": [[enemy_x, rear_z, 0.024525, false, 0, 0, 0]],
		"enemy_facts": [[enemy_scout, false, false]], "epoch": AiActRecorder.rules_epoch,
		"area": "edge", "board_d_in": 48.0, "neg_z": true, "zones": []}
	var ruling: Dictionary = core.call("deploy_break", JSON.stringify(q, "", true, true))
	assert_str(ruling.get("kind", "missing")).is_equal(kind)
	if gap_in == 9.0 and not enemy_scout:
		assert_float(ruling.gap_in).is_equal(9.0)
	table.lesson_placement_turn.emit("scout", 1, 1, [])
	table.lesson_placement_result.emit("scout", _unit(1, "special"), ruling)
	var now := facts.snapshot()
	for id in ["P-GF-SCOUT", "P-AOF-SCOUT"]:
		for step in ["formation", "enemy"]:
			assert_bool(LessonChecks.passes(_step(id, step), now, {})).is_equal(kind == "")


func test_scout_needs_its_own_first_round_seizure(id: String,
		test_parameters := [["P-GF-SCOUT"], ["P-AOF-SCOUT"]]) -> void:
	var scoring := _step(id, "scoring")
	var unit := {"arrival_round": 0, "obj_dist_in": [3.0], "shaken": false}
	var score := {"round": 1, "previous": [0], "owners": [1], "tags": {"special": unit}}
	var placement := {"stage": "scout", "slot": 1, "accepted": false}
	var now := {"last_score": score, "placements": {"special": placement}}
	assert_bool(LessonChecks.passes(scoring, now, {})).is_false()
	placement.accepted = true
	assert_bool(LessonChecks.passes(scoring, now, {})).is_true()
	score.round = 2
	assert_bool(LessonChecks.passes(scoring, now, {})).is_false()
	score.round = 1
	unit.obj_dist_in = [3.0001]
	assert_bool(LessonChecks.passes(scoring, now, {})).is_false()


func test_scout_roll_off_winner_places_first_then_alternates(id: String,
		test_parameters := [["P-GF-SCOUT"], ["P-AOF-SCOUT"]]) -> void:
	var turn := {"first": 2, "last": 2, "stage": "main", "main_total": [0, 0], "scouts_total": [2, 2]}
	var order := _step(id, "order")
	for slot in [2, 1, 2, 1]:
		var step: Dictionary = core.call("deploy_turn", JSON.stringify(turn))
		assert_int(step.slot).is_equal(slot)
		assert_str(step.stage).is_equal("scout")
		assert_bool(LessonChecks.passes(order, {"placement_turn": step}, {})).is_equal(slot == 1)
		turn.scouts_total[slot - 1] -= 1
		turn.last = slot
		turn.stage = "scout"
