extends GdUnitTestSuite
## Two rule facts the AI used to measure itself, now the rules core's answers:
## - Unit coherency (GF / AoF Core Rules v3.6.1 p.1, Movement: "Unit members must stay within 1” of at least one other
##   member, and within 9” of all other members"; GF Advanced Rulebook v3.6.0 p.12: "a coherency of 3” is allowed to
##   models at different elevations"): `SoloController.unit_coherent_now` asks `NmlCore.unit_coherency`.
## - The nearest model pair of a charge (Core Rules v3.6.1 p.1, Melee: "Charging models must move into base contact
##   with targets, or as close as possible"; Advanced v3.6.0 p.5: units measure from/to the closest model in each unit):
##   `SoloController.nearest_charge_vector` asks `NmlCore.nearest_contact_pair`.

const INCH: float = SoloController.INCHES_TO_METERS


## A probe core: answers both questions with planted values and records every request.
class Probe extends NmlCore:
	var pair := PackedFloat64Array()
	var coherent := true
	var asked: Array = []
	@warning_ignore("native_method_override")
	func nearest_contact_pair(a, b, _rules_epoch):
		asked.append(["pair", a.size() / 8, b.size() / 8])
		return pair
	@warning_ignore("native_method_override")
	func unit_coherency(query_json):
		var q: Dictionary = JSON.parse_string(query_json)
		asked.append(["coherency", (q["bases"] as Array).size(), float(q["max_chain_in"])])
		return {"valid": coherent, "isolated": [], "spread": [], "links": []}


var _real_core: Object


func before_test() -> void:
	_real_core = AiEv.core


func after_test() -> void:
	AiEv.core = _real_core   # statics leak across gdUnit tests


func _unit(pid: int, positions: Array) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = "coh_p%d" % pid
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


func _solo() -> SoloController:
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	return solo


## The charge's nearest pair is the core's: a planted pair (charger base 1, target base 0, 7.5") is what the AI's
## charge aim reads, gap and direction, never a pair the table measured itself.
func test_the_nearest_charge_pair_is_the_cores_answer() -> void:
	var charger := _unit(2, [Vector3(0.0, 0.0, 0.0), Vector3(0.3, 0.0, 0.0)])
	var target := _unit(1, [Vector3(0.3, 0.0, 0.5), Vector3(0.0, 0.0, 0.1)])
	var solo := _solo()
	var probe := Probe.new()
	probe.pair = PackedFloat64Array([7.5, 1.0, 0.0])
	AiEv.core = probe
	var nv: Dictionary = solo.nearest_charge_vector(charger, target)
	AiEv.core = _real_core
	assert_array(probe.asked).is_equal([["pair", 2, 2]])
	assert_float(float(nv["gap"])).override_failure_message("the gap must be the core's: %s" % nv).is_equal(7.5)
	assert_vector(nv["dir"] as Vector2).is_equal_approx(Vector2(0.0, 1.0), Vector2(0.0001, 0.0001))


## The coherency the arena audits and the door suites read is the core's: a planted "not coherent" for two bases in
## contact wins, and the door hands the core the unit's book chain (9").
func test_unit_coherency_is_the_cores_answer() -> void:
	var u := _unit(2, [Vector3(0.0, 0.0, 0.0), Vector3(0.026, 0.0, 0.0)])
	var solo := _solo()
	var probe := Probe.new()
	probe.coherent = false
	AiEv.core = probe
	var coherent := solo.unit_coherent_now(u)
	AiEv.core = _real_core
	assert_array(probe.asked).is_equal([["coherency", 2, 9.0]])
	assert_bool(coherent).override_failure_message("the coherency must be the core's").is_false()


## With the real core: two bases 2" apart edge to edge, one standing 2" higher, are linked (3" across a different
## elevation, Advanced v3.6.0 p.12); on the same level the 2" gap breaks the 1" chain. The table's own flat check
## read both as broken.
func test_the_real_core_links_models_at_different_elevations_up_to_3_inches() -> void:
	var r := 25.0 / 2.0 * 0.001
	var apart := 2.0 * INCH + 2.0 * r
	var solo := _solo()
	var raised := _unit(2, [Vector3(0.0, 0.0, 0.0), Vector3(apart, 2.0 * INCH, 0.0)])
	var level := _unit(2, [Vector3(0.0, 0.0, 0.0), Vector3(apart, 0.0, 0.0)])
	assert_bool(solo.unit_coherent_now(raised)).override_failure_message("3\" link across elevations").is_true()
	assert_bool(solo.unit_coherent_now(level)).override_failure_message("2\" gap on one level").is_false()


## With the real core the pair is the nearest bases, edge to edge, and the direction runs from the charger's base
## toward the target's on the table plane.
func test_the_real_core_names_the_nearest_pair_edge_to_edge() -> void:
	var r := 25.0 / 2.0 * 0.001
	var charger := _unit(2, [Vector3(0.0, 0.0, 0.0), Vector3(0.0, 0.0, 10.0 * INCH)])
	var target := _unit(1, [Vector3(0.0, 0.0, 30.0 * INCH), Vector3(0.0, 0.0, 14.0 * INCH)])
	var nv: Dictionary = _solo().nearest_charge_vector(charger, target)
	assert_float(float(nv["gap"])).is_equal_approx(4.0 - 2.0 * r / INCH, 0.001)
	assert_vector(nv["dir"] as Vector2).is_equal_approx(Vector2(0.0, 1.0), Vector2(0.0001, 0.0001))
	var none: Dictionary = _solo().nearest_charge_vector(charger, _unit(1, []))
	assert_float(float(none["gap"])).is_equal(INF)
	assert_vector(none["dir"] as Vector2).is_equal(Vector2.ZERO)
