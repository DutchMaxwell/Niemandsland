extends GdUnitTestSuite
## A player's caster moves through Dangerous terrain and casts (GF / AoF / GFF / AoFS Core Rules v3.6.1, Dangerous Terrain and
## Caster(X)). The terrain test is due as the models cross the ground, so it is rolled before the spell: once for the whole
## activation, with its own dice, and a caster it kills casts nothing.
## Real: the main scene, the terrain overlay, the card's Activate / End, the real drag, the table's cast, shot and charge.

const INCH := 0.0254
const TEMPEST := {"name": "Electric Tempest", "threshold": 2, "range_in": 12, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "damage", "hits": 4, "weapon_rules": ["Surge"]}}
const TEST := "takes one Dangerous terrain test for the whole unit"
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}

var _t: SkirmishTable
var _seer: GameUnit
var _foe: GameUnit
var _hero: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A Caster(2) of `tough` at `x`, joined by `with_hero` or not, a Dangerous cell at -7 in on its way, an enemy with 12 wounds at `foe_x`.
func _table(seat: String, tough: int, foe_x := 3.0, x := -11.0, with_hero := false) -> void:
	_t = await SkirmishTable.boot(self, seat)
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(-7.0 * INCH, 0, 0))] = TerrainRules.TerrainType.DANGEROUS
	_foe = _t.unit("gff", 2, "Near", 1, 12, foe_x, 0.0)
	_t.unit("gff", 2, "Far", 1, 1, 10.0, 30.0)
	_seer = _t.unit("gff", 1, "Seer", 1, tough, x, 0.0, BLADE if foe_x < 0.0 else {}, ["Caster(2)"])
	_seer.unit_properties["faction_folder"] = "human_inquisition"
	_seer.casts_current = 2
	if with_hero:
		_hero = _t.unit("gff", 1, "Captain", 1, 3, x, 1.5)
		EquipmentDistributor.attach_hero_to_unit(_hero, _seer)
	assert_bool(await _t.start(_seer)).is_true()


## The tray's next dice are `faces` (0 = any face but a 1).
func _next_dice(faces: Array) -> void:
	for s in range(1, 100000):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		if faces.all(func(f: int) -> bool:
			var d := rng.randi_range(1, 6)
			return d == f if f > 0 else d > 1):
			_t.main.seed_tray_rng(s)
			return
	fail("no seed rolls %s" % [faces])


func _at(needle: String) -> Array:
	return range(_t.lines.size()).filter(func(i: int) -> bool: return str(_t.lines[i]).contains(needle))


func _wounds() -> int:
	return (_seer.models[0] as ModelInstance).wounds_max - (_seer.models[0] as ModelInstance).wounds_current


## One test with `dice` dice of its own, one cast with one die of its own, the test first.
func _assert_test_then_cast(dice: int) -> void:
	var why := "\n".join(_t.lines)
	var tests := _at(TEST)
	var casts := _at("cast roll ")
	assert_int(tests.size()).override_failure_message("one terrain test:\n" + why).is_equal(1)
	assert_int(casts.size()).override_failure_message("one cast roll:\n" + why).is_equal(1)
	if tests.size() != 1 or casts.size() != 1:
		return
	assert_int(tests[0]).override_failure_message("the ground is crossed before the spell:\n" + why).is_less(casts[0])
	assert_int(str(_t.lines[tests[0] + 1]).get_slice(": ", 1).get_slice(" → ", 0).split(" ").size()) \
		.override_failure_message("the test's own dice:\n" + why).is_equal(dice)
	assert_int(str(_t.lines[_at("casting attempt")[0]]).get_slice(": ", 1).get_slice(" → ", 0).split(" ").size()) \
		.override_failure_message("the spell's own die:\n" + why).is_equal(1)


func test_the_test_comes_before_the_spell_and_only_once(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, 3)
	await _t.walk(_seer, 6.0, 0.0, CoreActivation.CAP_ADVANCE)
	_next_dice([6, 1, 6, 2])
	await SoloHarness.cast(_t.main, _seer, TEMPEST, [_foe])
	_assert_test_then_cast(3)
	assert_int(_wounds()).is_equal(1)
	assert_int(_seer.casts_current).is_equal(0)
	assert_bool(await CoreActivation.ground_test(_t.main, _seer)).is_true()   # a second door that asks rolls nothing
	await _t.end(_seer)
	_assert_test_then_cast(3)
	assert_int(_wounds()).override_failure_message("the End rolls no second test").is_equal(1)
	assert_int(_at("Seer activated").size()).is_equal(1)


## The rule's second trigger, "or that activate in it": the unit casts where it stands, then walks on.
func test_a_caster_that_activates_in_the_ground_is_tested_before_its_spell() -> void:
	await _table("H", 3, -3.0, -7.0)
	_next_dice([6, 1, 6, 2])
	await SoloHarness.cast(_t.main, _seer, TEMPEST, [_foe])
	_assert_test_then_cast(3)
	await _t.walk(_seer, 0.0, 6.0, CoreActivation.CAP_ADVANCE)
	await _t.end(_seer)
	_assert_test_then_cast(3)
	assert_int(_wounds()).is_equal(1)


## The test alone, as any door asks for it: an End and a second asker meanwhile wait, its dice are thrown once.
func test_every_door_waits_while_the_test_rolls() -> void:
	await _table("H", 3)
	await _t.walk(_seer, 6.0, 0.0, CoreActivation.CAP_ADVANCE)
	SoloHarness.instant(_t.main, false)
	var answers := []
	(func() -> void: answers.append(await CoreActivation.ground_test(_t.main, _seer))).call()
	assert_bool(await CoreActivation.ground_test(_t.main, _seer)).is_false()
	await _t.end(_seer)
	assert_bool(_seer.is_activated).is_false()
	assert_bool(_t.toast_shows("Finish the Dangerous terrain test first.")).is_true()
	var until := Time.get_ticks_msec() + 60000
	while answers.is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_array(answers).is_equal([true])
	SoloHarness.instant(_t.main)
	await _t.end(_seer)
	assert_int(_at(TEST).size()).override_failure_message("\n".join(_t.lines)).is_equal(1)
	assert_int(_at("Seer activated").size()).is_equal(1)


func test_a_caster_the_ground_kills_casts_nothing(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, 1)
	await _t.walk(_seer, 6.0, 0.0, CoreActivation.CAP_ADVANCE)
	_next_dice([1, 6])
	await SoloHarness.cast(_t.main, _seer, TEMPEST, [_foe])
	var why := "\n".join(_t.lines)
	assert_int(_at("cast roll ").size()).override_failure_message(why).is_equal(0)
	assert_int(_at("Seer is lost to Dangerous terrain: no spell, no attack, its activation ends").size()).override_failure_message(why).is_equal(1)
	assert_int(_seer.casts_current).is_equal(2)
	assert_bool(_seer.is_destroyed()).is_true()
	assert_int(_at("Seer activated").size()).override_failure_message("nobody is left, the activation ends:\n" + why).is_equal(1)
	assert_bool(CoreActivation.session_open(_seer.unit_id)).is_false()


## The host is the caster and falls, its joined hero stands: no spell, and the unit's activation stays open.
func test_a_caster_that_falls_beside_its_hero_casts_nothing() -> void:
	await _table("H", 1, 3.0, -11.0, true)
	await _t.walk(_seer, 6.0, 0.0, CoreActivation.CAP_ADVANCE)
	_next_dice([1, 6, 6, 6, 6])
	await SoloHarness.cast(_t.main, _seer, TEMPEST, [_foe])
	var why := "\n".join(_t.lines)
	assert_int(_at("cast roll ").size()).override_failure_message(why).is_equal(0)
	assert_int(_at("Seer fell in Dangerous terrain before the cast: no spell, no token spent").size()).override_failure_message(why).is_equal(1)
	assert_int(_seer.casts_current).is_equal(2)
	assert_bool(_hero.is_destroyed()).is_false()
	assert_bool(CoreActivation.session_open(_seer.unit_id)).override_failure_message(why).is_true()
	await _t.end(_seer)
	assert_int(_at(TEST).size()).override_failure_message("\n".join(_t.lines)).is_equal(1)
	assert_int(_at("Seer activated").size()).is_equal(1)


func test_the_wounds_of_the_test_count_for_morale_at_the_end(timeout := 180000) -> void:
	await _table("H", 3)
	await _t.walk(_seer, 6.0, 0.0, CoreActivation.CAP_ADVANCE)
	_next_dice([1, 1, 6, 2])
	await SoloHarness.cast(_t.main, _seer, TEMPEST, [_foe])
	assert_int(_at("orale").size()).override_failure_message("not before the end:\n" + "\n".join(_t.lines)).is_equal(0)
	await _t.end(_seer)
	assert_int(_at("orale test").size()).override_failure_message("one morale test at the end:\n" + "\n".join(_t.lines)).is_greater(0)


func test_a_spell_from_clear_ground_leaves_the_test_to_the_later_move(timeout := 180000) -> void:
	await _table("H", 3, 0.0)
	_next_dice([2])
	await SoloHarness.cast(_t.main, _seer, TEMPEST, [_foe])
	assert_int(_at(TEST).size()).is_equal(0)
	await _t.walk(_seer, 6.0, 0.0, CoreActivation.CAP_ADVANCE)
	await _t.end(_seer)
	assert_int(_at(TEST).size()).override_failure_message("\n".join(_t.lines)).is_equal(1)


## A charge by hand after a spell told the core its test was paid, though nobody had rolled it.
func test_a_charge_through_the_ground_after_a_spell_takes_the_test(timeout := 180000) -> void:
	await _table("H", 3, -2.0)
	_next_dice([2])
	await SoloHarness.cast(_t.main, _seer, TEMPEST, [_foe])
	await _t.walk(_seer, 9.0 - 1.26, 0.0, CoreActivation.CAP_CHARGE)
	SoloHarness.human_charge(_t.main, _seer, _foe)
	var until := Time.get_ticks_msec() + 20000
	while _at("Seer activated").is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	var why := "\n".join(_t.lines)
	assert_int(_at("Seer charges Near").size()).override_failure_message(why).is_equal(1)
	assert_int(_at(TEST).size()).override_failure_message(why).is_equal(1)
