extends GdUnitTestSuite
## Army books 3.6.1, Quick Shot lets the model that has it shoot after a Rush. A joined Hero that has it shoots after
## its unit's Rush, the unit does not.

const INCH := 0.0254
const SAID := "Quick Shot: Scholar shoots after its Rush action, Guard does not have it"

var t: SkirmishTable
var guard: GameUnit
var scholar: GameUnit
var enemy: GameUnit


func after_test() -> void:
	if t != null:
		t.teardown()


## The Guard and its joined Scholar of `pid`, `gap_in` inches from the enemy, both with a gun of `range_in`; the Scholar
## alone has `scholar_rules`.
func _setup(seat: String, pid: int, gap_in: float, range_in: int, scholar_rules: Array) -> void:
	t = await SkirmishTable.boot(self, seat)
	guard = t.unit("gf", pid, "Guard", 1, 1, -12, 0, {"name": "Rifle", "range_in": range_in, "attacks": 1, "count": 1, "rules": []})
	scholar = t.unit("gf", pid, "Scholar", 1, 3, -12, 1,
		{"name": "Bow", "range_in": range_in, "attacks": 2, "count": 1, "rules": []}, ["Hero"] + scholar_rules)
	for u in [guard, scholar]:
		u.unit_properties["faction_folder"] = "goblin_reclaimers"
	guard.unit_properties["attached_heroes"] = [scholar]
	scholar.unit_properties["attached_to"] = guard
	enemy = t.unit("gf", 3 - pid, "Enemy", 1, 6, -12 + gap_in, 0)


## The attack lines of the two weapons, as the table's log has them.
func _volley() -> Array:
	return t.lines.filter(func(l: String) -> bool: return l.contains("Rifle") or l.contains("Bow"))


func _rush_and_pick() -> void:
	assert_bool(await t.start(guard)).is_true()
	await t.main.solo_begin_auto(guard, AiDecision.Action.RUSH)
	var goal: Vector3 = guard.models[0].node.global_position + Vector3(11.0 * INCH, 0, 0)
	await SoloHarness.click_auto_point(t.main, goal)
	await t.runner.simulate_frames(1)
	await SoloHarness.click_auto_point(t.main, goal)


func test_a_joined_heros_quick_shot_fires_after_the_rush() -> void:
	await _setup("H", 1, 22.0, 18, ["Quick Shot"])
	await t.prepare_pick(enemy)
	await _rush_and_pick()
	assert_bool(SoloHarness.targeting_unit(t.main) == guard).override_failure_message("no shot pick: %s" % [t.lines]).is_true()
	assert_bool(await SoloHarness.click_target(t.main, enemy)).is_true()
	await t.runner.simulate_frames(5)
	assert_int(t.count(SAID)).override_failure_message("%s" % [t.lines]).is_equal(1)
	assert_str(str(_volley())).contains("Bow").not_contains("Rifle")


## A marker only a Rush reaches sends the computer's unit forward; the Scholar's bow is then in range.
func test_the_computers_joined_hero_shoots_after_the_rush() -> void:
	await _setup("A", 2, 22.0, 12, ["Quick Shot"])
	enemy.is_activated = true
	t.main.solo_controller.objectives_provider = func() -> Array: return [Vector3(-1.0 * INCH, 0, 0)]
	await RoundHarness.run_both_ai_round(t.main, 2)
	assert_int(t.count(SAID)).override_failure_message("%s" % [t.lines]).is_equal(1)
	assert_str(str(_volley())).contains("Bow").not_contains("Rifle")


## High Elves' Shadow Sisters all dead, their joined Hero left alone: their Quick Shot went with them.
func test_a_dead_units_own_quick_shot_opens_nothing_for_its_hero() -> void:
	t = await SkirmishTable.boot(self, "H")
	guard = t.unit("aof", 1, "Shadow Sisters", 1, 3, -12.0, 0.0, {}, ["Quick Shot"])
	scholar = t.unit("aof", 1, "Scholar", 1, 3, -12.0, 1.0, {}, ["Hero"])
	for u: GameUnit in [guard, scholar]:
		u.unit_properties["faction_folder"] = "high_elves"
	guard.unit_properties["attached_heroes"] = [scholar]
	scholar.unit_properties["attached_to"] = guard
	assert_bool(CoreActivation.quick_shot(guard, null)).is_true()
	(guard.models[0] as ModelInstance).is_alive = false
	assert_bool(CoreActivation.quick_shot(guard, null)).is_false()


## A Rush whose end only the Guard's gun reaches from: nothing lights up, nothing is asked.
func test_a_target_only_the_unit_reaches_is_not_lit() -> void:
	await _setup("H", 1, 30.0, 24, ["Quick Shot"])
	(scholar.source_data as OPRApiClient.OPRUnit).weapons[0].range_value = 6
	await _rush_and_pick()
	assert_object(SoloHarness.targeting_unit(t.main)).override_failure_message("%s" % [t.lines]).is_null()
