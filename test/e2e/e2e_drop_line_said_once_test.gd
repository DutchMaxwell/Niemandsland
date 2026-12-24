extends GdUnitTestSuite
## A move line the drop said is not said again, neither by a further drag that changes nothing in it nor when the
## activation resolves. Enforce Movement Limit is off, so an over-long drag stands and names itself.

const INCH := 0.0254
const SAID := "Scout: a model moved 8.0\" - the Advance allowance is 6.0\"."

var _table: SkirmishTable
var _unit: GameUnit
var _enforce: bool


func before_test() -> void:
	_enforce = GraphicsSettings.enforce_movement_limit


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _enforce
	if _table != null:
		_table.teardown()


func _start(count := 1) -> void:
	_table = await SkirmishTable.boot(self, "H")
	GraphicsSettings.enforce_movement_limit = false
	_unit = _table.unit("gf", 1, "Scout", count, 3, -10.0, 0.0)
	for i in count:
		(_unit.models[i] as ModelInstance).node.global_position.z = i * 1.8 * INCH
	_table.unit("gf", 2, "Foe", 1, 3, 14.0, 0.0)
	assert_bool(await _table.start(_unit)).is_true()


func test_the_drops_line_is_not_said_again_at_the_end() -> void:
	await _start()
	await _table.walk(_unit, 8.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_int(_table.count(SAID)).override_failure_message("%s" % [_table.lines]).is_equal(1)
	await _table.end(_unit)
	assert_bool(_unit.is_activated).is_true()
	assert_int(_table.count(SAID)).override_failure_message("%s" % [_table.lines]).is_equal(1)


func test_the_second_model_does_not_repeat_the_first_ones_line() -> void:
	await _start(2)
	await _table.walk(_unit, 8.0, 0.0, CoreActivation.CAP_ADVANCE, [_unit.models[0]])
	await _table.walk(_unit, 8.0, 0.0, CoreActivation.CAP_ADVANCE, [_unit.models[1]])
	assert_int(_table.count(SAID)).override_failure_message("%s" % [_table.lines]).is_equal(1)
