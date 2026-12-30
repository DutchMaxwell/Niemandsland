extends GdUnitTestSuite
## A marker order hands the move door the whole band (from the way-to-marker epoch), and the rules core stops the walk
## where the way to the marker ends: a 12" Rush round a wall's end reaches a marker 6" straight ahead.

const IN_M := 0.0254

var _epoch0 := 0


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch   # statics leak across gdUnit tests — restored in after_test


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0


## Inches from the marker where a 12" Rush ends: one 32 mm model at (0,-3), the marker at (0,3), and the wall (if
## any) from x=-24 to x=4 between them.
func _gap_after_rush(wall: bool, epoch: int) -> float:
	AiActRecorder.rules_epoch = epoch
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var unit := GameUnit.new()
	unit.unit_id = "walker"
	unit.unit_properties = {"player_id": 2, "name": "Walker", "quality": 4, "defense": 4, "base_size_round": 32,
		"special_rules": []}
	var model := ModelInstance.new()
	model.unit = unit
	model.is_alive = true
	model.properties = {"tough": 1}
	model.node = auto_free(Node3D.new())
	add_child(model.node)
	model.node.global_position = Vector3(0, 0, -3.0 * IN_M)
	unit.models.append(model)
	army.game_units = {unit.unit_id: unit}
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	var marker := Vector3(0, 0, 3.0 * IN_M)
	solo.objectives_provider = func() -> Array: return [marker]
	if wall:
		solo.walls_provider = func() -> Array: return [[Vector2(-24.0 * IN_M, 0), Vector2(4.0 * IN_M, 0)]]
	solo.execute_intent(ActIntent.make(unit, AiDecision.Action.RUSH, null, marker, 12.0, false,
		{"to_objective": true}), {})
	return MoveIntent.distance_inches(model.node.global_position, marker)


func test_a_rush_round_a_wall_end_reaches_its_marker() -> void:
	var way := AiActRecorder.EPOCH_WAY_TO_MARKER
	assert_float(_gap_after_rush(true, way - 1)).is_greater(3.0)
	assert_float(_gap_after_rush(true, way)).is_less_equal(3.0)
	assert_float(_gap_after_rush(false, way)).is_equal_approx(_gap_after_rush(false, way - 1), 0.001)
