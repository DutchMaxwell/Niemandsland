extends GdUnitTestSuite
## GF / AoF Core Rules v3.6.1 p. 1, Move: a unit on foot ends a move without a charge 1" clear of every other unit, also when a
## model is pulled back to its unit at the end of the move. The player's Auto move and the computer's own activation, in the real
## main scene. A player's own drag stays warned and allowed: e2e_end_within_an_inch_test.gd.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const INCH := 0.0254
const WARN := "within 1\" of"
const CARBINE := {"name": "Carbine", "range_in": 12, "attacks": 1, "count": 2, "rules": []}

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## Two models of `player`, 2.2" apart, at x = -20; one of the same side `ahead` / `aside` inches from the first; the enemy far ahead.
func _stand(player: int, ahead: float, aside: float, far: float) -> Array[GameUnit]:
	var walkers := _t.unit("gf", player, "Walkers", 2, 1, -20.0, 0.0, CARBINE)
	(walkers.models[1] as ModelInstance).node.global_position += Vector3(0, 0, 1.0 * INCH)
	var beside := _t.unit("gf", player, "Beside", 1, 1, -20.0 + ahead, aside)
	beside.is_activated = true
	var foe := _t.unit("gf", 3 - player, "Foe", 1, 6, -20.0 + far, 0.0)
	_t.unit("gf", 3 - player, "Rest", 1, 6, 30.0, 20.0)
	return [walkers, beside, foe]


## Base to base, inches, from the nearest of the two models.
func _gap(walkers: GameUnit, beside: GameUnit) -> float:
	var to := (beside.models[0] as ModelInstance).node.global_position
	var near := INF
	for m: ModelInstance in walkers.models:
		var at := m.node.global_position
		near = minf(near, Vector2(at.x - to.x, at.z - to.z).length())
	return near / INCH - 2.0 * 0.016 / INCH


## The move of `units[0]` went somewhere, ended clear of `units[1]`, and the table names no break.
func _ended_clear(units: Array[GameUnit], from: Vector3) -> void:
	await E2EBoot.settle(get_tree())
	var said := "\n".join(_t.lines)
	var walked := from.distance_to((units[0].models[0] as ModelInstance).node.global_position) / INCH
	assert_float(walked).override_failure_message("it moves: %s" % said).is_greater(1.0)
	assert_float(_gap(units[0], units[1])).override_failure_message("%.3f\" from Beside: %s" % [_gap(units[0], units[1]), said]).is_greater_equal(0.99)
	assert_bool(said.contains(WARN)).override_failure_message(said).is_false()


func test_an_auto_advance_ends_clear(ahead: float, aside: float, test_parameters := [[3.0, 1.0], [3.0, 2.0], [4.0, 2.0]]) -> void:
	_t = await SkirmishTable.boot(self, "H")
	var units := _stand(1, ahead, aside, 18.0)
	var from := (units[0].models[0] as ModelInstance).node.global_position
	assert_bool(await _t.start(units[0])).is_true()
	await SoloHarness.auto_verb(_t.main, units[0], AiDecision.Action.ADVANCE, units[2])
	await _ended_clear(units, from)


func test_the_computers_advance_ends_clear() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var units := _stand(2, 3.0, 2.0, 18.0)
	var from := (units[0].models[0] as ModelInstance).node.global_position
	await ReplacedTable.computer_activation(_t.main)
	await _ended_clear(units, from)
