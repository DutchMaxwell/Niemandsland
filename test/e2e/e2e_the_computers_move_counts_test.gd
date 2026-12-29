extends GdUnitTestSuite
## A computer unit that moved in its own activation has moved, whether it shot afterwards or not, and leaving a transport is such a
## move (GF / AoF Core Rules v3.6.1, Transport). The rules that hold only for who has not moved read that mark, for the squad and
## for its joined Hero. Real: the main scene, the computer's whole activation, the player's shot at it.

var _t: SkirmishTable
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## The computer's squad (with a Hero when `joined`), alone or aboard a truck, and the player's unit `gap` inches away. It acts when `acts`.
func _table(sys: String, joined: bool, aboard: bool, gap: float, acts := true) -> GameUnit:
	_t = await SkirmishTable.boot(self, "S")
	var main = _t.main
	var tray := Node3D.new()
	main.add_child(tray)
	main.opr_army_manager.army_trays[2] = tray
	var gun := {"name": "Rifle", "range_in": 12, "attacks": 2, "count": 3, "rules": []}
	var squad := _t.unit(sys, 2, "Squad", 3, 1, -20.0, 0.0, gun, ["Screened"])
	squad.unit_properties["faction_folder"] = "change_disciples"
	if joined:
		var hero := _t.unit(sys, 2, "Hero", 1, 3, -20.0, 1.5, gun, ["Screened"])
		hero.unit_properties["faction_folder"] = "change_disciples"
		EquipmentDistributor.attach_hero_to_unit(hero, squad)
	if aboard:
		var truck := _t.unit(sys, 2, "Truck", 1, 6, -22.0, 0.0, {}, ["Transport(11)"])
		truck.activate(1)
		assert_bool(main.opr_army_manager.set_unit_embarked(squad, truck, true)).is_true()
	_foe = _t.unit(sys, 1, "Foe", 3, 3, -20.0 + gap, 0.0, {"name": "Cannon", "range_in": 48, "attacks": 1, "count": 3, "rules": []})
	main.seed_tray_rng(7)
	if acts:
		assert_object(await main._solo_activate_one_ai()).is_same(squad)
	return squad


func _marks(squad: GameUnit) -> Array:
	return ([squad] + squad.get_attached_heroes()).map(func(u: GameUnit) -> Array:
		return [int(u.unit_properties.get("moved_round", -1)), int(u.unit_properties.get("act_moved_round", -1))])


## 14" away it shoots after its move, 38" away it only moves, 7" away it charges.
func test_every_member_has_moved(sys: String, joined: bool, aboard: bool, gap: float, test_parameters := [
		["gf", false, true, 14.0], ["gf", true, true, 14.0], ["aof", true, true, 14.0],
		["gf", true, true, 38.0], ["aof", false, true, 38.0],
		["gf", true, false, 14.0], ["gf", true, false, 38.0], ["aof", false, false, 38.0], ["aof", true, false, 7.0],
		["aofr", true, true, 14.0], ["aofr", true, true, 38.0], ["aofr", true, false, 38.0]]) -> void:
	var squad := await _table(sys, joined, aboard, gap)
	for mark: Array in _marks(squad):
		assert_array(mark).override_failure_message("%s\n%s" % [_marks(squad), "\n".join(_t.lines)]).is_equal([1, 1])


## Screened protects the squad until it has acted and moved, and not one shot longer.
func test_the_players_shot_at_it(acts: bool, aboard: bool, gap: float, test_parameters := [
		[false, false, 38.0], [true, false, 38.0], [true, true, 14.0]]) -> void:
	var squad := await _table("gf", false, aboard, gap, acts)
	assert_bool(await _t.start(_foe)).is_true()
	_t.lines.clear()
	await _t.shoot(_foe, squad)
	var said := "\n".join(_t.lines)
	assert_str(said).contains("Foe")
	assert_bool(said.contains("Screened")).override_failure_message(said).is_equal(not acts)
