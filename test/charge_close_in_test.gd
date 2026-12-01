extends GdUnitTestSuite
## The table's doors to the charge close-in and the book pile-in (`CoreActivation.charge_close_in` / `CoreActivation.pile_in`,
## core `mv::close_in`, from `PENDING_EPOCH_CHARGE_CLOSE_IN`). The geometry is the core's and is tested there
## (core/nml-core/src/tests/sim/charge_precision.rs); this suite pins the table's gate: below the epoch the close-in is off
## and the pile-in is the table's own, so a game at the recorded epoch plays as before.

const IN := 0.0254

var _epoch := 0


class FakeMain extends Node:
	var solo_controller: SoloController


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch


func _unit(pid: int, id: String, positions: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = id
	u.unit_properties = {"player_id": pid, "name": id, "quality": 4, "defense": 4}
	for p in positions:
		var m := ModelInstance.new()
		m.is_alive = true
		var n := Node3D.new()
		add_child(n)
		n.global_position = Vector3((p as Vector2).x * IN, 0.0, (p as Vector2).y * IN)
		m.node = n
		u.models.append(m)
	return u


func _scene() -> Array:
	var charger := _unit(2, "charger", [Vector2(0.0, 1.3), Vector2(1.4, 1.3)])
	var target := _unit(1, "target", [Vector2(0.0, 0.0), Vector2(1.4, 0.0), Vector2(0.7, -3.0)])
	target.unit_properties["special_rules"] = ["Flying"]   # the pile-in skirts walls (none here)
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {charger.unit_id: charger, target.unit_id: target}
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	var main: FakeMain = auto_free(FakeMain.new())
	main.solo_controller = solo
	return [main, charger, target]


func _ends(u: GameUnit) -> Array:
	var out: Array = []
	for m in u.models:
		out.append((m as ModelInstance).node.global_position)
	return out


## Below the pending epoch the charge close-in moves nothing.
func test_the_close_in_is_off_below_its_epoch() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.PENDING_EPOCH_CHARGE_CLOSE_IN - 1
	var s := _scene()
	var before := _ends(s[1])
	assert_array(CoreActivation.charge_close_in(s[0], s[1], s[2])).is_empty()
	assert_array(_ends(s[1])).is_equal(before)


## Below the pending epoch the pile-in is the table's own: the same moves `SoloController.pile_in` makes on a twin board.
func test_the_pile_in_below_its_epoch_is_the_tables_own() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.PENDING_EPOCH_CHARGE_CLOSE_IN - 1
	var a := _scene()
	var b := _scene()
	var door: Array = CoreActivation.pile_in(a[0], a[2], a[1])
	var own: Array = (b[0] as FakeMain).solo_controller.pile_in(b[2], b[1])
	assert_int(door.size()).is_equal(own.size())
	assert_int(door.size()).is_greater(0)   # the far model piles in: the comparison is not vacuous
	assert_array(_ends(a[2])).is_equal(_ends(b[2]))


## The extension carries both doors with the argument types the table sends; a stale handle is refused, not a crash.
func test_the_core_doors_answer_with_the_tables_arguments() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_object(core).is_not_null()
	var closed: Dictionary = core.charge_close_in(987654, "charger", "target", PackedVector3Array([Vector3.ZERO]), 12.0,
		AiActRecorder.PENDING_EPOCH_CHARGE_CLOSE_IN)
	assert_bool(bool(closed.get("ok", true))).is_false()
	assert_str(str(closed.get("reason", ""))).is_equal("unknown handle")
	var piled: Dictionary = core.pile_in(987654, "target", "charger", AiActRecorder.PENDING_EPOCH_CHARGE_CLOSE_IN)
	assert_str(str(piled.get("reason", ""))).is_equal("unknown handle")
