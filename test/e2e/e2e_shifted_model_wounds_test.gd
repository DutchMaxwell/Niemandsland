extends GdUnitTestSuite
## A player lets a model go so close to a friend that the bases would overlap: the table moves it clear. The Dangerous terrain
## test of that move (GF / AoF / GFF / AoFS Core Rules v3.6.1, Dangerous Terrain: one wound for each 1) still wounds the unit,
## whatever ends or uses the activation. The wounds were lost: the core landed them on the spot of the release.
## Real: the main scene, the terrain overlay, the real drag with its shift, the card's Activate / End, the table's shot and cast.

const INCH := 0.0254
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const TEMPEST := {"name": "Electric Tempest", "threshold": 2, "range_in": 12, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "damage", "hits": 1, "weapon_rules": []}}

var _t: SkirmishTable
var _unit: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A unit of player 1 with `tough` wounds at x -11, a Dangerous cell at -7 on its way, a friend beside x -5 (`gap` inches from the
## release), an enemy at x 3. `seat`: "H" one table, "O" the host, "G" the guest of an online room.
func _table(sys: String, seat: String, tough: int, gap := 1.0, rules: Array = []) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(-7.0 * INCH, 0, 0))] = TerrainRules.TerrainType.DANGEROUS
	_foe = _t.unit(sys, 2, "Near", 1, 12, 3.0, 0.0, BLADE)
	_t.unit(sys, 1, "Friend", 1, 3, -5.0, gap)
	_unit = _t.unit(sys, 1, "Walker", 1, tough, -11.0, 0.0, {}, rules)


## Activate, walk 6" onto the friend's base: the model stands beside the spot it was let go at.
func _walk_onto_the_friend() -> void:
	assert_bool(await _t.start(_unit)).is_true()
	await _t.walk(_unit, 6.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float((_unit.models[0] as ModelInstance).node.global_position.distance_to(Vector3(-5.0 * INCH, 0.0, 0.0)) / INCH) \
		.override_failure_message("the setup: the table shifted the model").is_greater(0.1)


## The next `dice` dice hold exactly `ones` ones.
func _next_dice(dice: int, ones: int) -> void:
	for s in range(1, 100000):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		if range(dice).filter(func(_i: int) -> bool: return rng.randi_range(1, 6) == 1).size() == ones:
			_t.main.seed_tray_rng(s)
			return
	fail("no seed rolls %d ones" % ones)


## The ones of the terrain test's own roll, read off the line after the test's.
func _ones_rolled() -> int:
	for i in _t.lines.size() - 1:
		if str(_t.lines[i]).begins_with("Walker takes one Dangerous terrain test"):
			return str(_t.lines[i + 1]).get_slice(": ", 1).get_slice(" → ", 0).split(" ").count("1")
	return 0


func _lost(gu: GameUnit) -> int:
	return gu.models.reduce(func(n: int, m: ModelInstance) -> int: return n + m.wounds_max - m.wounds_current, 0)


@warning_ignore("unused_parameter")
func test_the_ground_wounds_a_shifted_model(sys: String, seat: String, what: String, test_parameters := [
		["gff", "H", "shot"], ["gff", "H", "end"], ["gff", "H", "spell"], ["gff", "O", "shot"],
		["gff", "G", "shot"], ["gff", "G", "end"], ["gff", "G", "spell"], ["aofs", "H", "shot"], ["gf", "H", "end"], ["aof", "H", "end"]]) -> void:
	await _table(sys, seat, 9, 1.0, ["Caster(2)"] if what == "spell" else [])
	if what == "spell":
		_unit.unit_properties["faction_folder"] = "human_inquisition"
		_unit.casts_current = 2
	await _walk_onto_the_friend()
	_next_dice(10, 4)   # nine for the ground and one for a cast, whichever comes first
	if what == "spell":
		await SoloHarness.cast(_t.main, _unit, TEMPEST, [_foe])
	elif what == "shot":
		await _t.shoot(_unit, _foe)
	await _t.end(_unit)
	assert_int(_t.count("Walker takes one Dangerous terrain test")).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(_ones_rolled()).is_greater(2)
	assert_int(_lost(_unit)).override_failure_message("one wound for each 1:\n%s" % "\n".join(_t.lines)).is_equal(_ones_rolled())


## A wound that kills lands too: the unit is gone.
func test_the_ground_kills_a_shifted_model() -> void:
	await _table("gff", "H", 1)
	await _walk_onto_the_friend()
	_next_dice(1, 1)
	await _t.end(_unit)
	assert_bool(_unit.is_destroyed()).override_failure_message("\n".join(_t.lines)).is_true()


## The unit and its joined hero are both shifted: every wound of the one test lands on one of them.
func test_the_ground_wounds_a_shifted_unit_with_its_hero() -> void:
	await _table("gff", "H", 3)
	var hero := _t.unit("gff", 1, "Captain", 1, 3, -11.0, -1.4)
	EquipmentDistributor.attach_hero_to_unit(hero, _unit)
	assert_bool(await _t.start(_unit)).is_true()
	await _t.walk(_unit, 6.0, 0.0, CoreActivation.CAP_ADVANCE, _unit.get_alive_models_with_attached())
	_next_dice(6, 5)
	await _t.end(_unit)
	assert_int(_t.count("Walker takes one Dangerous terrain test")).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(_lost(_unit) + _lost(hero)).override_failure_message("\n".join(_t.lines)).is_equal(5)


## A model fell earlier in this activation: the living models have moved up, the core still counts them as it saw them. The slot
## names the model of the Start. A dead one, one of another unit and one without an activation of its own stay a reported fault.
func test_the_slot_is_the_one_of_the_start() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var squad := _t.unit("gff", 1, "Squad", 3, 3, -11.0, 0.0)
	var other := _t.unit("gff", 1, "Other", 1, 3, 0.0, 10.0)
	assert_bool(await _t.start(squad)).is_true()
	var fallen: ModelInstance = squad.models[0]
	var last: ModelInstance = squad.models[2]
	fallen.apply_damage(3)
	var nowhere := Vector3(0.5, 0.0, 0.5)
	await _land(squad, squad, 2, nowhere)
	assert_int(last.wounds_current).is_equal(2)
	assert_int((squad.models[1] as ModelInstance).wounds_current).is_equal(3)
	for case in [[squad, squad, 0], [squad, squad, 3], [squad, other, 0], [other, other, 0]]:
		await assert_error(func() -> void: await _land(case[0], case[1], case[2], nowhere)) \
			.is_push_error("CoreActivation.land_step: no model of %s at %s" % [(case[1] as GameUnit).unit_id, nowhere])
	assert_int((other.models[0] as ModelInstance).wounds_current).is_equal(3)


func _land(active: GameUnit, gu: GameUnit, slot: int, at: Vector3) -> void:
	await CoreActivation.land_step(_t.main, active, [{"unit": gu.unit_id, "models": [
		{"at": at, "slot": slot, "wounds_left": 2, "dead": false}]}], CoreActivation._start_models(_t.main), {})
