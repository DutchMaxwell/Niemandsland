extends GdUnitTestSuite
## The computer's squad and its Hero have a step each after their shot (Hit & Run, GF army book v3.6.1; Harassing, AoF army book v3.6.1; GF /
## AoF Core Rules v3.6.1 p. 2, Hero): who may take it goes, the others stand. Real: the main scene, the computer's whole activation. Its plan
## is given: it holds and fires.

const HoldingComputer := preload("res://test/support/holding_computer.gd")
const INCH := SkirmishTable.INCH

var _t: SkirmishTable
var _pair: Array


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	_pair = []


## Squad and Hero fire at a unit 12" to the east; `guns`: who has one, `rules` of each. `at_edge`: the table ends behind them. Where they stood.
func _fires(sys: String, guns: Array, rules: Array, at_edge := false) -> Array:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(249)
	var x := -4.0
	var gun := func(has: bool) -> Dictionary:
		return {"name": "Rifle" if has else "Sword", "range_in": 24 if has else 0, "attacks": 2, "count": 1, "rules": []}
	var squad := _t.unit(sys, 2, "Squad", 1, 3, x, 0.0, gun.call(guns[0]), rules[0])
	var hero := _t.unit(sys, 2, "Captain", 1, 3, x, 1.5, gun.call(guns[1]), rules[1])
	for u: GameUnit in [squad, hero]:
		u.unit_properties["faction_folder"] = "custodian_brothers" if sys == "gf" else "dark_elves"
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	var foe := _t.unit(sys, 1, "Foe", 1, 18, x + 12.0, 0.0)
	_pair = [squad, hero]
	if at_edge:   # their bases a tenth of an inch from it, the enemy as far away as before
		var rim: float = SoloController.model_base_radius_m(squad.models[0]) / INCH + 0.1 - _t.main.table.table_size.x * 6.0
		for u: GameUnit in [squad, hero, foe]:
			u.models[0].node.global_position.x += (rim - x) * INCH
	_t.main.seed_tray_rng(7)
	HoldingComputer.take_seat(_t, foe)
	var from := _places()
	assert_object(await _t.main._solo_activate_one_ai()).is_same(squad)
	assert_int(_lines("fires at Foe").size()).override_failure_message("fixture: no shot\n" + _said()).is_equal(1)
	return from


func _places() -> Array:
	return _pair.map(func(u: GameUnit) -> Vector3: return (u.models[0] as ModelInstance).node.global_position)


func _said() -> String:
	return "\n".join(_t.lines)


func _used() -> Array:
	return _pair.map(func(u: GameUnit) -> bool: return int(u.unit_properties.get("hit_and_run_round", -1)) == 1)


func _lines(about: String) -> Array:
	return _t.lines.filter(func(l: String) -> bool: return l.contains(about))


func test_who_may_step_goes_and_the_other_one_stands(sys: String, rule: String, guns: Array, has: Array, who: int, test_parameters := [
		["gf", "Hit & Run", [true, true], [true, false], 0], ["gf", "Hit & Run", [true, true], [false, true], 1],
		["aof", "Harassing", [true, false], [true, true], 0], ["aof", "Harassing", [false, true], [true, true], 1]]) -> void:
	var from := await _fires(sys, guns, has.map(func(h: bool) -> Array: return [rule] if h else []))
	var far := range(2).map(func(i: int) -> float: return _places()[i].distance_to(from[i]) / INCH)
	assert_float(far[who]).override_failure_message(_said()).is_between(0.3, 3.05)
	assert_float(far[1 - who]).override_failure_message("the other one moved %s\n%s" % [far, _said()]).is_less(0.001)
	assert_array(_used()).override_failure_message(_said()).is_equal([who == 0, who == 1])
	assert_array(_lines("steps up to")).override_failure_message(_said()).has_size(1)
	assert_str("".join(_lines("steps up to"))).contains("%s: %s steps up to 3\" after its attack" % [rule, _pair[who].get_name()])
	assert_array(_lines("stays put")).override_failure_message(_said()).is_empty()


## With the edge of the table behind them nobody finds a place: one line with the reason, and the use of the round stays.
func test_who_finds_no_place_says_so_once(has: Array, test_parameters := [[[true, false]], [[false, true]]]) -> void:
	var from := await _fires("gf", [true, true], has.map(func(h: bool) -> Array: return ["Hit & Run"] if h else []), true)
	assert_array(_places()).override_failure_message("from %s to %s\n%s" % [from, _places(), _said()]).is_equal(from)
	assert_array(_used()).is_equal([false, false])
	assert_array(_lines("steps up to")).override_failure_message(_said()).is_empty()
	assert_array(_lines("stays put")).override_failure_message(_said()).has_size(1)
	assert_str("".join(_lines("stays put"))).contains("Hit & Run: Squad stays put - who may step finds no place with the unit")
