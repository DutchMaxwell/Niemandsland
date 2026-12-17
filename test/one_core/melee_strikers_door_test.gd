extends GdUnitTestSuite
## Who Can Strike (GF / AoF Core Rules v3.6.1 p.1, Melee: "Models within 3” of enemies must strike with all
## melee weapons"; 2" across and 4" up before rules 3.6). The strike reach and the count of models within it are
## rules-core facts: the table's base-edge count and its centre-space form both ask the core and return its
## answer, nothing of their own. Which target the AI prefers stays an AI choice that reads the same count.

const INCH: float = SoloController.INCHES_TO_METERS


## A probe core: answers the strike counts with planted values and records every request.
class StrikersProbe extends NmlCore:
	var answer := 0
	var asked: Array = []
	@warning_ignore("native_method_override")
	func melee_strikers(striker, enemy, rules_epoch):
		asked.append(["edge", striker.size() / 8, enemy.size() / 8, rules_epoch])
		return answer
	@warning_ignore("native_method_override")
	func melee_strikers_centre(striker, enemy, rules_epoch):
		asked.append(["centre", striker.size() / 3, enemy.size() / 3, rules_epoch])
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
	u.unit_id = "strikers_p%d" % pid
	u.unit_properties = {"player_id": pid, "name": "U%d" % pid, "quality": 4, "defense": 4, "base_size_round": 25}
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


## Two bases in contact strike on every measure; a planted 0 is what the table's base-edge count returns, and the
## request carries the striker's own models, the enemy's models and the record's epoch.
func test_the_base_edge_strike_count_is_the_cores_answer() -> void:
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	var striker := _unit(1, [Vector3.ZERO, Vector3(0.026, 0.0, 0.0)])
	var enemy := _unit(2, [Vector3(-0.026, 0.0, 0.0)])
	var probe := StrikersProbe.new()
	probe.answer = 0
	AiEv.core = probe
	var count := solo.striking_models_for(striker, enemy)
	AiEv.core = _real_core
	assert_int(count).override_failure_message("striking_models_for must return the core's count").is_equal(0)
	assert_array(probe.asked).contains([["edge", 2, 1, AiActRecorder.rules_epoch]])


## The centre-space form asks the core too: a planted 5 for two positions far out of reach.
func test_the_centre_space_strike_count_is_the_cores_answer() -> void:
	var probe := StrikersProbe.new()
	probe.answer = 5
	AiEv.core = probe
	var count := SoloController.striking_models([Vector3.ZERO, Vector3(1.0, 0.0, 0.0)], [Vector3(20.0, 0.0, 0.0)])
	AiEv.core = _real_core
	assert_int(count).override_failure_message("striking_models must return the core's count").is_equal(5)
	assert_array(probe.asked).contains([["centre", 2, 1, AiActRecorder.rules_epoch]])


## With the real core the epoch fork is the core's: 2.5" edge gap strikes from rules 3.6 (3" reach), not before (2").
func test_the_real_core_answers_the_reach_of_each_epoch() -> void:
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	var striker := _unit(1, [Vector3.ZERO])
	var enemy := _unit(2, [Vector3(2.5 * INCH + 0.025, 0.0, 0.0)])
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36 - 1
	assert_int(solo.striking_models_for(striker, enemy)).is_equal(0)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	assert_int(solo.striking_models_for(striker, enemy)).is_equal(1)
