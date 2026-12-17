extends GdUnitTestSuite
## The pile-in contact spots (GF / AoF Core Rules v3.6.1 p.1, Melee: "Charging models must move into base contact
## with targets, or as close as possible, and then defenders must do the same by moving up to 3”"). Where each
## defender model may end in base contact with a charger base - on that base's contact circle, no two spots on top
## of each other - is a rules-core fact: the table's pile-in asks the core and steps toward its answer.

const INCH: float = SoloController.INCHES_TO_METERS


## A probe core: answers the contact spots with planted values and records every request.
class SlotsProbe extends NmlCore:
	var answer := PackedVector2Array()
	var asked: Array = []
	@warning_ignore("native_method_override")
	func charge_contact_slots(movers, radii, bases):
		asked.append([movers.size(), radii.size(), bases.size() / 3])
		return answer


var _real_core: Object
var _saved_epoch: int


func before_test() -> void:
	_real_core = AiEv.core
	_saved_epoch = AiActRecorder.rules_epoch


func after_test() -> void:
	AiEv.core = _real_core   # statics leak across gdUnit tests
	AiActRecorder.rules_epoch = _saved_epoch


func _unit(pid: int, positions: Array) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = "slots_p%d" % pid
	u.unit_properties = {"player_id": pid, "name": "U%d" % pid, "quality": 4, "defense": 4, "base_size_round": 25,
		"special_rules": ["Flying"]}
	for pos in positions:
		var m := ModelInstance.new()
		m.is_alive = true
		var n: Node3D = auto_free(Node3D.new())
		add_child(n)
		n.global_position = pos
		m.node = n
		m.unit = u
		u.models.append(m)
	return u


## The legacy pile-in (records below the close-in epoch) steps every model toward the core's spot: a planted spot
## 1" to the side of each defender moves it sideways, never at the charger as the table's own fan would.
func test_the_legacy_pile_in_steps_toward_the_cores_spots() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_113_CHARGE_CLOSE_IN - 1
	var charger := _unit(2, [Vector3.ZERO])
	charger.unit_id = "charger"
	var defender := _unit(1, [Vector3(0.0, 0.0, 0.08)])
	defender.unit_id = "defender"
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {charger.unit_id: charger, defender.unit_id: defender}
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	var probe := SlotsProbe.new()
	probe.answer = PackedVector2Array([Vector2(1.0, 0.08 / INCH)])
	AiEv.core = probe
	var moves: Array = solo.pile_in(defender, charger)
	AiEv.core = _real_core
	assert_array(probe.asked).is_equal([[1, 1, 1]])
	assert_int(moves.size()).is_equal(1)
	var end: Vector3 = (defender.models[0] as ModelInstance).node.global_position
	assert_float(end.x).override_failure_message("the step must head for the core's spot").is_greater(0.9 * INCH)
	assert_float(end.z).is_equal_approx(0.08, 0.0005)
