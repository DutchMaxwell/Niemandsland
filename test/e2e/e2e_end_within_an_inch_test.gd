extends GdUnitTestSuite
## GF Core Rules 3.6.1 (General Movement): a unit may come within 1" of another unit only when it charges.
## Warn and allow: the move stands and the core step that resolves the activation names the break in one battle-log line.
## Real: the main scene, the card's Activate / End, the real drag and drop door, the table's Fight click.

const INCH := 0.0254
const WARN := "ends its move within 1\" of"
const FIXTURE := "res://test/fixtures/card_list_gf_custodian_brothers_1000.json"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}

var _t: SkirmishTable


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "H")


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## P1 "Walkers" (one model) at x = -10, a P2 "Foe" far off so that the game stays open. Default bases are 1.26" wide.
func _walkers(weapon: Dictionary = {}) -> GameUnit:
	var u := _t.unit("gf", 1, "Walkers", 1, 6, -10.0, 0.0, weapon)
	_t.unit("gf", 2, "Far", 1, 1, 20.0, 10.0)
	return u


## Start, drag `dx` inches along x, End; returns the lines of the warning.
func _walk_and_end(u: GameUnit, dx: float) -> Array:
	assert_bool(await _t.start(u)).override_failure_message("Start: %s" % [_t.lines]).is_true()
	if dx != 0.0:
		await _t.walk(u, dx, 0.0, CoreActivation.CAP_ADVANCE)
	await _t.end(u)
	assert_bool(u.is_activated).override_failure_message("End spends it: %s" % [_t.lines]).is_true()
	return _warnings()


func _warnings() -> Array:
	return _t.lines.filter(func(l: String) -> bool: return l.contains(WARN))


## The move stands and one line names both units.
func _named(lines: Array, mover: GameUnit, other: GameUnit) -> void:
	assert_int(lines.size()).override_failure_message("one warning: %s" % [_t.lines]).is_equal(1)
	assert_str(str(lines[0]) if not lines.is_empty() else "") \
		.starts_with("%s %s %s without charging (" % [mover.get_name(), WARN, other.get_name()])


func test_a_walk_up_to_an_enemy_is_named(timeout := 120000) -> void:
	var u := _walkers()
	var foe := _t.unit("gf", 2, "Foe", 1, 1, -4.0, 0.0)
	_named(await _walk_and_end(u, 4.3), u, foe)   # the gap after the walk: about 0.4"


func test_a_walk_up_to_a_friend_is_named(timeout := 120000) -> void:
	var u := _walkers()
	var friend := _t.unit("gf", 1, "Friend", 1, 1, -4.0, 0.0)
	_named(await _walk_and_end(u, 4.3), u, friend)


func test_a_walk_that_stops_short_is_silent(timeout := 120000) -> void:
	var u := _walkers()
	_t.unit("gf", 2, "Foe", 1, 1, -4.0, 0.0)
	assert_array(await _walk_and_end(u, 2.5)).override_failure_message(str(_t.lines)).is_empty()   # about 2.2" left


func test_a_unit_that_did_not_move_is_silent(timeout := 120000) -> void:
	var u := _walkers()
	_t.unit("gf", 2, "Foe", 1, 1, -8.3, 0.0)   # about 0.4" from the start
	assert_array(await _walk_and_end(u, 0.0)).override_failure_message(str(_t.lines)).is_empty()


## A real Fight: the charger ends beside a friend as well, and a charge stays silent.
func test_a_charge_is_silent(timeout := 180000) -> void:
	var u := _walkers(BLADE)
	var foe := _t.unit("gf", 2, "Foe", 1, 6, -4.0, 0.0)   # no melee weapon: nothing strikes back
	_t.unit("gf", 1, "Beside", 1, 1, -5.3, 1.6)
	assert_bool(await _t.start(u)).override_failure_message("Start: %s" % [_t.lines]).is_true()
	await _t.walk(u, 4.7, 0.0, CoreActivation.CAP_CHARGE)
	await _t.aim(u, foe, true)
	assert_bool(u.is_activated).override_failure_message("the Fight spends it: %s" % [_t.lines]).is_true()
	assert_array(_warnings()).override_failure_message(str(_t.lines)).is_empty()


func test_a_joined_hero_beside_its_unit_is_silent(timeout := 120000) -> void:
	var u := _walkers()
	var hero := _t.unit("gf", 1, "Boss", 1, 3, -10.0, 1.6)
	u.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = u
	assert_bool(await _t.start(u)).override_failure_message("Start: %s" % [_t.lines]).is_true()
	await _t.walk(u, 3.0, 0.0, CoreActivation.CAP_ADVANCE, [u.models[0], hero.models[0]])
	await _t.end(u)
	assert_array(_warnings()).override_failure_message(str(_t.lines)).is_empty()


func test_a_passenger_is_not_measured(timeout := 120000) -> void:
	var u := _walkers()
	var inside := _t.unit("gf", 1, "Inside", 1, 1, -4.0, 0.0)
	inside.unit_properties["embarked_in"] = "a transport"
	assert_array(await _walk_and_end(u, 4.3)).override_failure_message(str(_t.lines)).is_empty()


func test_an_aircraft_is_not_measured(timeout := 120000) -> void:
	var u := _walkers()
	_t.unit("gf", 2, "Flyer", 1, 1, -4.0, 0.0, {}, ["Aircraft"])
	assert_array(await _walk_and_end(u, 4.3)).override_failure_message(str(_t.lines)).is_empty()


## The same with a unit of an imported list, moved by the player's drag.
func test_an_imported_unit_that_walks_up_to_an_enemy_is_named(timeout := 180000) -> void:
	assert_bool(_t.main.set_table_system("gf", "P1")).is_true()
	await _t.import_list(FIXTURE, 1)
	await _t.runner.simulate_frames(4)
	var all: Array = _t.main.opr_army_manager.game_units.values()
	var fit := all.filter(func(g: GameUnit) -> bool:
		return CoreActivation.is_core_unit(_t.main, g) and g.models.size() > 1 and g.get_attached_to() == null and g.get_attached_heroes().is_empty())
	assert_array(fit).override_failure_message("a unit of the list the core takes: %s" % [_t.lines]).is_not_empty()
	var u := fit[0] as GameUnit
	var row := 0
	for g: GameUnit in all:
		var at := -10.0 if g == u else -20.0 - 3.0 * row
		row += 1
		for j in g.models.size():
			(g.models[j] as ModelInstance).node.global_position = Vector3(at * INCH, 0.0, j * 1.6 * INCH)
	var foe := _t.unit("gf", 2, "Foe", 1, 1, -4.0, 0.0)
	assert_bool(await _t.start(u)).override_failure_message("Start: %s" % [_t.lines]).is_true()
	await _t.walk(u, 4.3, 0.0, CoreActivation.CAP_ADVANCE)
	await _t.end(u)
	_named(_warnings(), u, foe)
