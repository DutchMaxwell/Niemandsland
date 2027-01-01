extends GdUnitTestSuite

const RollLog := preload("res://test/support/roll_log_facade.gd")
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
func _table(seat: String, tough: int, foe_x := 3.0, x := -11.0, with_hero := false, z := 0.0) -> void:
	_t = await SkirmishTable.boot(self, seat)
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(-7.0 * INCH, 0, 0))] = TerrainRules.TerrainType.DANGEROUS
	_foe = _t.unit("gff", 2, "Near", 1, 12, foe_x, 0.0)
	_t.unit("gff", 2, "Far", 1, 1, 10.0, 30.0)
	_seer = _t.unit("gff", 1, "Seer", 1, tough, x, z, BLADE if foe_x < 0.0 else {}, ["Caster(2)"])
	_seer.unit_properties["faction_folder"] = "human_inquisition"
	_seer.casts_current = 2
	if with_hero:
		_hero = _t.unit("gff", 1, "Captain", 1, 3, x, z + 1.5, {"name": "Pistol", "range_in": 12, "attacks": 1, "count": 1, "rules": []})
		EquipmentDistributor.attach_hero_to_unit(_hero, _seer)
	assert_bool(await _t.start(_seer)).is_true()


## The tray's next dice are `faces` (0 = any face but a 1).
func _next_dice(faces: Array) -> void:
	assert_bool(SkirmishTable.next_dice(_t.main, faces)).override_failure_message("no seed rolls %s" % [faces]).is_true()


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
	_t.main.dice_roller_control.roll_started.connect(
		func() -> void: RollLog.lay.call_deferred(_t.main, [6, 6, 6]), CONNECT_ONE_SHOT)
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
	_next_dice([6, 6, 6])
	await _t.end(_seer)
	assert_int(_at(TEST).size()).override_failure_message("\n".join(_t.lines)).is_equal(1)


## A charge by hand after a spell told the core its test was paid, though nobody had rolled it.
func test_a_charge_through_the_ground_after_a_spell_takes_the_test(timeout := 180000) -> void:
	await _table("H", 3, -2.0)
	_next_dice([2])
	await SoloHarness.cast(_t.main, _seer, TEMPEST, [_foe])
	await _t.walk(_seer, 9.0 - 1.26, 0.0, CoreActivation.CAP_CHARGE)
	_next_dice([6, 6, 6])
	SoloHarness.human_charge(_t.main, _seer, _foe)
	var until := Time.get_ticks_msec() + 20000
	while _at("Seer activated").is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	var why := "\n".join(_t.lines)
	assert_int(_at("Seer charges Near").size()).override_failure_message(why).is_equal(1)
	assert_int(_at(TEST).size()).override_failure_message(why).is_equal(1)


## Leaves the move through `door`: "spell" casts, "shot" shoots, "charge" fights, "end" ends the activation.
func _through(door: String) -> void:
	match door:
		"spell":
			await SoloHarness.cast(_t.main, _seer, TEMPEST, [_foe])
		"shot":
			await _t.shoot(_seer, _foe)
		"end":
			await _t.end(_seer)
		"charge":
			SoloHarness.human_charge(_t.main, _seer, _foe)
			var until := Time.get_ticks_msec() + 20000
			while _at("Seer activated").is_empty() and Time.get_ticks_msec() < until:
				await get_tree().process_frame


## One terrain test of `dice` dice, before the first cast or hit roll of its door.
func _assert_one_test(dice: int) -> void:
	var why := "\n".join(_t.lines)
	var tests := _at(TEST)
	assert_int(tests.size()).override_failure_message("one terrain test:\n" + why).is_equal(1)
	if tests.size() != 1:
		return
	assert_int(str(_t.lines[tests[0] + 1]).get_slice(": ", 1).get_slice(" → ", 0).split(" ").size()) \
		.override_failure_message("the test's own dice:\n" + why).is_equal(dice)
	for roll in _at("cast roll "):
		assert_int(tests[0]).override_failure_message("the ground comes first:\n" + why).is_less(roll)


## Core Rules v3.6.1, Dangerous Terrain: one model that moves across it is enough, the unit rolls a die per wound it has left. The
## host (1) walks past the cell, its joined hero (3) walks through it, both start and end on clear ground.
func test_a_joined_hero_that_crosses_alone_is_tested(door: String, seat: String, test_parameters := [
		["spell", "H"], ["spell", "S"], ["spell", "O"], ["shot", "H"], ["shot", "S"], ["shot", "O"],
		["end", "H"], ["end", "S"], ["end", "O"], ["charge", "H"]]) -> void:
	await _table(seat, 1, -2.0 if door == "charge" else 3.0, -11.0, true, -0.8)
	await _t.walk(_seer, 8.03 if door == "charge" else 6.0, 0.0,
		CoreActivation.CAP_CHARGE if door == "charge" else CoreActivation.CAP_ADVANCE, _seer.models + _hero.models)
	_next_dice([6, 6, 6, 6])
	await _through(door)
	_assert_one_test(4)


## The movement book lost the first leg of the walk (a take-back, a move it never saw): the straight line stands in for it.
func test_a_broken_path_is_tested_by_its_straight_line(door: String, test_parameters := [["spell"], ["shot"], ["end"]]) -> void:
	await _table("H", 3)
	await _t.walk(_seer, 1.0, 0.0, CoreActivation.CAP_ADVANCE)
	_t.main.move_trails.ledger.entries.clear()
	await _t.walk(_seer, 5.0, 0.0, CoreActivation.CAP_ADVANCE)
	_next_dice([6, 6, 6])
	await _through(door)
	_assert_one_test(3)


## The core measures a joined hero's own weapon from where the hero stands: 14 in away at the start, 8 in after the walk.
func test_a_joined_hero_shoots_from_where_it_walked() -> void:
	await _table("H", 3, 3.0, -11.0, true, 4.0)
	await _t.walk(_seer, 6.0, 0.0, CoreActivation.CAP_ADVANCE, _seer.models + _hero.models)
	_next_dice([6, 6, 6, 6, 6, 6])
	await _through("shot")
	assert_int(_at("Pistol").size()).override_failure_message("\n".join(_t.lines)).is_greater(0)


## A hero pushed by less than the core counts as a move leaves the unit standing: under Rush it may still shoot.
func test_a_nudged_hero_leaves_its_unit_standing() -> void:
	await _table("H", 3, 3.0, -11.0, true, 4.0)
	_t.main.object_manager.set_movement_cap(CoreActivation.CAP_RUSH)
	var m := _hero.models[0] as ModelInstance
	assert_bool(await _t.drop(m, m.node.global_position + Vector3(0.05 * INCH, 0, 0), 0.05)).is_true()
	await _through("shot")
	assert_int(_at("Seer fires Rifle").size()).override_failure_message("\n".join(_t.lines)).is_greater(0)


## The check before the player aims reads the same move as the shot: a joined hero that walked under Rush bars his unit from shooting.
func test_a_hero_that_rushed_keeps_its_unit_from_aiming() -> void:
	await _table("H", 3, 3.0, -11.0, true, 4.0)
	await _t.walk(_seer, 1.0, 0.0, CoreActivation.CAP_RUSH, _hero.models)
	assert_str(CoreActivation.attack_refusal(_t.main, _seer, false)).contains("rushed this activation")
