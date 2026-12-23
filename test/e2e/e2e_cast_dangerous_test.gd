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


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A Caster(2) of `tough` at x = -11 in, a Dangerous cell at -7 in on its way, an enemy with 12 wounds at `foe_x`.
func _table(seat: String, tough: int, foe_x := 3.0) -> void:
	_t = await SkirmishTable.boot(self, seat)
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(-7.0 * INCH, 0, 0))] = TerrainRules.TerrainType.DANGEROUS
	_foe = _t.unit("gff", 2, "Near", 1, 12, foe_x, 0.0)
	_t.unit("gff", 2, "Far", 1, 1, 10.0, 30.0)
	_seer = _t.unit("gff", 1, "Seer", 1, tough, -11.0, 0.0, BLADE if foe_x < 0.0 else {}, ["Caster(2)"])
	_seer.unit_properties["faction_folder"] = "human_inquisition"
	_seer.casts_current = 2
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
	await _t.end(_seer)
	_assert_test_then_cast(3)
	assert_int(_wounds()).override_failure_message("the End rolls no second test").is_equal(1)
	assert_int(_at("Seer activated by P1").size()).is_equal(1)


## The End took the dice of the waiting spell (or ended the activation under it, on clear ground) and the spell was lost.
func test_an_end_pressed_while_the_spell_rolls_waits(across: bool, test_parameters := [[true], [false]]) -> void:
	await _table("H", 3, 3.0 if across else 0.0)
	if across:
		await _t.walk(_seer, 6.0, 0.0, CoreActivation.CAP_ADVANCE)
	SoloHarness.instant(_t.main, false)
	var done := [false]
	(func() -> void:
		await SoloHarness.cast(_t.main, _seer, TEMPEST, [_foe])
		done[0] = true).call()
	await _t.end(_seer)
	assert_bool(_seer.is_activated).is_false()
	assert_bool(_t.toast_shows("Finish the spell first.")).is_true()
	var until := Time.get_ticks_msec() + 60000
	while not done[0] and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(done[0]).is_true()
	SoloHarness.instant(_t.main)
	await _t.end(_seer)
	assert_int(_at("cast roll ").size()).override_failure_message("\n".join(_t.lines)).is_equal(1)
	if across:
		_assert_test_then_cast(3)
	assert_bool(_at("Seer activated by P1").size() == 1).override_failure_message("\n".join(_t.lines)).is_true()


func test_a_caster_the_ground_kills_casts_nothing(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, 1)
	await _t.walk(_seer, 6.0, 0.0, CoreActivation.CAP_ADVANCE)
	_next_dice([1, 6])
	await SoloHarness.cast(_t.main, _seer, TEMPEST, [_foe])
	var why := "\n".join(_t.lines)
	assert_int(_at("cast roll ").size()).override_failure_message(why).is_equal(0)
	assert_int(_at("Seer fell in Dangerous terrain before the cast: no spell, no token spent").size()).override_failure_message(why).is_equal(1)
	assert_int(_seer.casts_current).is_equal(2)
	assert_bool(_seer.is_destroyed()).is_true()
	assert_int(_at("Seer activated by P1").size()).override_failure_message("nobody is left, the activation ends:\n" + why).is_equal(1)
	assert_bool(CoreActivation.session_open(_seer.unit_id)).is_false()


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
	while _at("Seer activated by P1").is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	var why := "\n".join(_t.lines)
	assert_int(_at("Seer charges Near").size()).override_failure_message(why).is_equal(1)
	assert_int(_at(TEST).size()).override_failure_message(why).is_equal(1)
