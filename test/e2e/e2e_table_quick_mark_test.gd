extends GdUnitTestSuite
## Army books 3.6.1, a Quick Shot mark: the computer's unit may shoot after a Rush only at the enemy that carries it.

const INCH := 0.0254

var t: SkirmishTable
var archers: GameUnit
var marked: GameUnit
var plain: GameUnit


func after_test() -> void:
	if t != null:
		t.teardown()


## The computer's three archers 12" short of the middle with a 12" gun, a marker that sends them forward, and two enemies
## `marked_x` and `plain_x` inches from the middle; `rules` are the archers' own.
func _rush_round(marked_x: float, plain_x: float, rules: Array = []) -> void:
	t = await SkirmishTable.boot(self, "A")
	archers = t.unit("gf", 2, "Archers", 3, 1, -12, 0, {"name": "Bow", "range_in": 12, "attacks": 2, "count": 3, "rules": []}, rules)
	archers.unit_properties["faction_folder"] = "goblin_reclaimers"
	marked = t.unit("gf", 1, "Marked", 1, 6, marked_x, 0)
	plain = t.unit("gf", 1, "Plain", 1, 6, plain_x, 2)
	marked.unit_properties["spell_records"] = [{"spell": "Test Spell", "hit_mod": 0, "def_mod": 0, "casting_mod": 0,
		"morale_mod": 0, "range_in": 0, "advance_in": 0, "rush_in": 0, "grants_rule": "Quick Shot", "scope": "",
		"beneficiary": "attackers", "duration": "once"}]
	plain.is_activated = true   # so the marked one is the enemy the computer walks at
	t.main.solo_controller.objectives_provider = func() -> Array: return [Vector3(-1.0 * INCH, 0, 0)]
	await RoundHarness.run_both_ai_round(t.main, 2)


func _lines(part: String) -> Array:
	return t.lines.filter(func(l: String) -> bool: return l.contains(part))


## The marked enemy stays out of reach, the other one is in reach after the Rush: no volley, and the core refuses nothing.
func test_the_mark_on_one_enemy_opens_no_volley_at_another() -> void:
	await _rush_round(30.0, 10.0)
	assert_array(_lines("Bow")).override_failure_message("%s" % [t.lines]).is_empty()
	assert_array(_lines("cannot")).override_failure_message("%s" % [t.lines]).is_empty()


func test_the_marked_enemy_is_shot_after_the_rush() -> void:
	await _rush_round(10.0, 30.0)
	assert_str(str(_lines("Bow"))).override_failure_message("%s" % [t.lines]).contains("Marked").not_contains("Plain")


func test_an_own_quick_shot_counts_for_every_enemy() -> void:
	await _rush_round(30.0, 10.0, ["Quick Shot"])
	assert_str(str(_lines("Bow"))).override_failure_message("%s" % [t.lines]).contains("Plain")


## The volley itself picks a target per weapon, nearest first: after the Rush it has to pass the unmarked one by.
func test_the_volley_after_a_rush_passes_a_nearer_unmarked_enemy_by() -> void:
	t = await SkirmishTable.boot(self, "A")
	archers = t.unit("gf", 2, "Archers", 3, 1, -1, 0, {"name": "Bow", "range_in": 12, "attacks": 2, "count": 3, "rules": []})
	marked = t.unit("gf", 1, "Marked", 1, 6, 9, 0)
	plain = t.unit("gf", 1, "Plain", 1, 6, 4, 2)
	marked.unit_properties["spell_records"] = [{"spell": "Test Spell", "hit_mod": 0, "def_mod": 0, "casting_mod": 0,
		"morale_mod": 0, "range_in": 0, "advance_in": 0, "rush_in": 0, "grants_rule": "Quick Shot", "scope": "",
		"beneficiary": "attackers", "duration": "once"}]
	t.main._solo_core_ai_h = CoreActivation.capture(t.main, true)   # the board an activation starts from
	await t.main._run_ai_shooting({"unit": archers, "action": AiDecision.Action.RUSH, "can_shoot": true, "shoot": true, "target": marked})
	assert_str(str(_lines("Bow"))).override_failure_message("%s" % [t.lines]).contains("Marked").not_contains("Plain")
	assert_array(_lines("cannot")).override_failure_message("%s" % [t.lines]).is_empty()
